# frozen_string_literal: true

require "open3"
require "rbconfig"
require "shellwords"

module Nero
  # A secret from the OS keyring, looked up by service and account. Not registered by
  # default: `require "nero/keyring"`.
  #
  #   password: !secret/keyring [grimmory, gert]                              # [service, account]
  #   password: !secret/keyring [grimmory, !ref grimmory.username]
  #   password: !secret/keyring [grimmory, gert, !env? GRIMMORY_PASSWORD]     # fallback
  #
  # macOS: the Keychain, via `security find-generic-password -s <service> -a <account> -g`.
  # Linux/BSD: the Secret Service (gnome-keyring, KWallet, KeePassXC), via
  # `secret-tool lookup service <service> account <account>`.
  #
  # A missing entry or an unavailable keyring (tool not installed, no backend for this OS,
  # timeout) gives the fallback when there is one, nil with all_optional, and is an error
  # otherwise.
  class KeyringTag < BaseTag
    BACKENDS = %i[security secret_tool].freeze

    # The keyring could not be asked (as opposed to: asked, and no such entry).
    Unavailable = Class.new(StandardError)
    private_constant :Unavailable

    # backend: nil picks by OS. :security or :secret_tool forces one. Anything responding to
    #   call(service, account) replaces the lookup (Windows, `pass`, a password manager's
    #   CLI): it returns the secret, or nil when there is none.
    # attributes: the two attribute names secret-tool looks up. Entries stored by tools that
    #   name them differently (Python keyring and go-keyring: service/username) need
    #   `attributes: %w[service username]`. Not used on macOS.
    # timeout: seconds before the tool is killed, e.g. a locked keyring waiting for an
    #   unlock dialog nobody sees. nil waits forever.
    def initialize(backend: nil, attributes: %w[service account], timeout: 5)
      unless backend.nil? || backend.respond_to?(:call) || BACKENDS.include?(backend)
        raise ArgumentError, "unknown backend #{backend.inspect} (expected one of #{BACKENDS.inspect} or a callable)"
      end
      unless attributes.is_a?(Array) && attributes.size == 2 && attributes.all? { _1.is_a?(String) && !_1.empty? }
        raise ArgumentError, "attributes: expects two names, e.g. %w[service account], got #{attributes.inspect}"
      end

      @backend = backend
      @attributes = attributes
      @timeout = timeout
    end

    def resolve(args, context:)
      if (problem = invalid_args(args))
        # The arguments are not echoed: a nested tag may have resolved to a secret.
        context.add_error("!secret/keyring expects [service, account] or [service, account, fallback], #{problem}")
        return
      end
      service, account, fallback = args

      begin
        secret = lookup(service, account)
        # An empty secret is a missing one, as for !env and !credentials.
        return secret unless secret.nil? || secret == ""
        problem = "no keyring entry for service=#{service} account=#{account}#{store_hint(service, account)}"
      rescue Unavailable => e
        problem = e.message
      end

      return fallback unless fallback.nil?
      return if context.all_optional?

      context.add_error("!secret/keyring: #{problem}")
      nil
    end

    private

    def invalid_args(args)
      return "got a mapping" if args.is_a?(Hash)
      return "got #{args.size} argument#{"s" unless args.size == 1}" unless (2..3).cover?(args.size)

      "service and account must be non-empty strings" unless args.first(2).all? { _1.is_a?(String) && !_1.empty? }
    end

    def lookup(service, account)
      return @backend.call(service, account) if @backend.respond_to?(:call)

      argv = lookup_command(backend, service, account)
      out, err, status = run(argv)
      if status.success?
        # Exactly one newline, not strip: a password may end in a space.
        return (backend == :security) ? keychain_password(err) : out.delete_suffix("\n")
      end
      return if not_found?(status, err)

      detail = err.to_s.strip
      # stdout is never shown: it may hold (part of) a secret.
      raise Unavailable, "#{argv.first} failed (exit #{status.exitstatus})#{": #{detail}" unless detail.empty?}"
    end

    def backend
      return @backend if @backend

      case host_os
      when /darwin/ then :security
      when /linux|bsd/ then :secret_tool
      else raise Unavailable, "no keyring backend for #{host_os} (pass one: Nero::KeyringTag.new(backend: ...))"
      end
    end

    def host_os = RbConfig::CONFIG["host_os"]

    def lookup_command(backend, service, account)
      case backend
      # The full path: part of macOS, and not something to pick up from PATH.
      # -g, not -w: -w prints a secret with non-ASCII characters as hex, which can't be told
      # from a secret that is a hex string.
      when :security then ["/usr/bin/security", "find-generic-password", "-s", service, "-a", account, "-g"]
      when :secret_tool then ["secret-tool", "lookup", @attributes[0], service, @attributes[1], account]
      end
    end

    # What `security -g` writes to stderr: `password: "s3cr3t"`, or, with anything but
    # printable ASCII in it, `password: 0x70C3A4  "p\303\244"`. Nothing for an empty one.
    def keychain_password(err)
      case err
      when /^password: 0x(\h+)/
        secret = [$1].pack("H*").force_encoding(Encoding::UTF_8)
        secret.valid_encoding? ? secret : secret.b
      when /^password: "(.*)"$/
        $1
      end
    end

    # security: 44 is errSecItemNotFound. secret-tool: exit 1 without a word.
    def not_found?(status, err)
      case backend
      when :security then status.exitstatus == 44
      when :secret_tool then status.exitstatus == 1 && err.to_s.strip.empty?
      end
    end

    # How to add the entry, for the error message. Both commands ask for the secret.
    def store_hint(service, account)
      return "" if @backend.respond_to?(:call)

      s, a = service.shellescape, account.shellescape
      command = case backend
      when :security then "security add-generic-password -U -s #{s} -a #{a} -w"
      when :secret_tool then "secret-tool store --label=#{s} #{@attributes[0]} #{s} #{@attributes[1]} #{a}"
      end
      " (add it with: #{command})"
    end

    # => [stdout, stderr, Process::Status]. An argument array, so no shell is involved.
    def run(argv)
      Open3.popen3(*argv) do |stdin, stdout, stderr, wait|
        stdin.close
        readers = [stdout, stderr].map { |io| Thread.new { io.read } }
        unless wait.join(@timeout)
          begin
            Process.kill("KILL", wait.pid)
          rescue Errno::ESRCH
            # gone already
          end
          readers.each(&:kill)
          raise Unavailable, "#{argv.first} did not answer within #{@timeout}s (is the keyring locked?)"
        end
        [*readers.map(&:value), wait.value]
      end
    rescue Errno::ENOENT
      hint = (argv.first == "secret-tool") ? " (it is part of libsecret)" : ""
      raise Unavailable, "#{argv.first} is not installed#{hint}"
    end
  end
end
