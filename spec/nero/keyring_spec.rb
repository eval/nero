# frozen_string_literal: true

require "open3"
require "rbconfig"
require "nero"
require "nero/keyring"

RSpec.describe "!secret/keyring" do
  def status(code) = instance_double(Process::Status, exitstatus: code, success?: code.zero?)

  # A tag whose tool "ran" with this result; argv holds what it was asked to run.
  def tag_running(os, out: "", err: "", exit: 0, **opts)
    Nero::KeyringTag.new(**opts).tap do |tag|
      allow(tag).to receive(:host_os).and_return(os)
      allow(tag).to receive(:run) { |argv| (@argv = argv) && [out, err, status(exit)] }
    end
  end

  def load(yaml, tag, **opts)
    Nero.load(yaml, environ: {}, **opts) { _1.add_tag("secret/keyring", tag) }
  end

  def load_secret(tag, args = "[grimmory, gert]", **opts) = load("a: !secret/keyring #{args}", tag, **opts)["a"]

  describe "on macOS" do
    it "asks security, which writes the password to stderr" do
      expect(load_secret(tag_running("darwin24", out: "keychain: ...\n", err: %(password: "s3cr3t"\n)))).to eq("s3cr3t")
      expect(@argv).to eq(%w[/usr/bin/security find-generic-password -s grimmory -a gert -g])
    end

    describe "the password" do
      samples { |err| load_secret(tag_running("darwin24", err: "#{err}\n")) }

      sample %(password: " pass word "), " pass word "
      sample %(password: "say "hi" \\o/"), %(say "hi" \\o/)
      # anything but printable ASCII comes as hex, followed by an escaped form
      sample %(password: 0x70C3A4737377C3B6726420E29C93  "p\\303\\244ssw\\303\\266rd \\342\\234\\223"), "pässwörd ✓"
      sample %(password: 0x610A62  "a\\012b"), "a\nb"
      sample %(password: 0xFF  "\\377"), "\xFF".b
      sample "password: ", Nero::ParseError, /no keyring entry/
      sample "", Nero::ParseError, /no keyring entry/
    end

    it "takes exit 44 as not found, and says how to add the entry" do
      expect { load_secret(tag_running("darwin24", exit: 44, err: "could not be found"), "[my app, gert]") }
        .to raise_error(Nero::ParseError, /no keyring entry for service=my app account=gert \(add it with: security add-generic-password -U -s my\\ app -a gert -w\)/)
    end

    it "reports another failure with stderr, never stdout" do
      tag = tag_running("darwin24", exit: 51, out: "s3cr3t", err: "User interaction is not allowed.\n")
      expect { load_secret(tag) }.to raise_error(Nero::ParseError) do |e|
        expect(e.message).to include("/usr/bin/security failed (exit 51): User interaction is not allowed.")
        expect(e.message).not_to include("s3cr3t")
      end
    end
  end

  describe "on Linux" do
    it "asks secret-tool" do
      expect(load_secret(tag_running("linux", out: "s3cr3t"))).to eq("s3cr3t")
      expect(@argv).to eq(%w[secret-tool lookup service grimmory account gert])
    end

    it "takes a silent exit 1 as not found, and says how to add the entry" do
      expect { load_secret(tag_running("linux-gnu", exit: 1)) }
        .to raise_error(Nero::ParseError, /no keyring entry .*\(add it with: secret-tool store --label=grimmory service grimmory account gert\)/)
    end

    it "reports an exit 1 with a message as a failure" do
      expect { load_secret(tag_running("linux", exit: 1, err: "Cannot autolaunch D-Bus without X11 $DISPLAY")) }
        .to raise_error(Nero::ParseError, /secret-tool failed \(exit 1\): Cannot autolaunch D-Bus/)
    end

    it "looks up other attribute names with attributes:" do
      tag = tag_running("linux", exit: 1, attributes: %w[service username])
      expect { load_secret(tag) }.to raise_error(Nero::ParseError, /secret-tool store --label=grimmory service grimmory username gert/)
      expect(@argv).to eq(%w[secret-tool lookup service grimmory username gert])
    end

    it "uses secret-tool on BSD too" do
      load_secret(tag_running("freebsd14", out: "x"))
      expect(@argv.first).to eq("secret-tool")
    end
  end

  describe "the value" do
    samples { |out| load_secret(tag_running("linux", out:)) }

    sample "s3cr3t\n", "s3cr3t"
    sample "s3cr3t\n\n", "s3cr3t\n"
    sample " pass word ", " pass word "
    sample "", Nero::ParseError, /no keyring entry/
    sample "\n", Nero::ParseError, /no keyring entry/
  end

  describe "arguments" do
    samples { |args| load("user: gert\nempty: \"\"\na: !secret/keyring #{args}", tag_running("linux", out: "s3cr3t"))["a"] }

    sample "[grimmory, gert]", "s3cr3t"
    sample "[grimmory, !ref user]", "s3cr3t"
    sample "[grimmory, !env [NOPE, gert]]", "s3cr3t"
    sample "grimmory", Nero::ParseError, /expects \[service, account\] or \[service, account, fallback\], got 1 argument$/
    sample "", Nero::ParseError, /got 0 arguments/
    sample "[a, b, c, d]", Nero::ParseError, /got 4 arguments/
    sample "{service: grimmory}", Nero::ParseError, /got a mapping/
    sample "[grimmory, !env? NOPE]", Nero::ParseError, /service and account must be non-empty strings/
    sample "[grimmory, !ref empty]", Nero::ParseError, /service and account must be non-empty strings/
    sample "[grimmory, 1]", Nero::ParseError, /service and account must be non-empty strings/

    it "passes a ref on to the tool" do
      load("user: gert\na: !secret/keyring [grimmory, !ref user]", tag_running("linux", out: "x"))
      expect(@argv.last).to eq("gert")
    end

    it "doesn't echo arguments: a nested tag may have resolved to a secret" do
      expect { Nero.load("a: !secret/keyring [!env S]", environ: {"S" => "s3cr3t"}) }
        .to raise_error(Nero::ParseError) { expect(_1.message).not_to include("s3cr3t") }
    end
  end

  describe "when the keyring can't be asked" do
    it "reports a tool that is not installed" do
      tag = Nero::KeyringTag.new(backend: :secret_tool)
      allow(Open3).to receive(:popen3).and_raise(Errno::ENOENT)
      expect { load_secret(tag) }.to raise_error(Nero::ParseError, /secret-tool is not installed \(it is part of libsecret\)/)
    end

    it "reports an OS without a backend" do
      expect { load_secret(tag_running("mingw32")) }
        .to raise_error(Nero::ParseError, /no keyring backend for mingw32 \(pass one: Nero::KeyringTag.new\(backend: \.\.\.\)\)/)
    end

    it "kills a tool that doesn't answer within timeout:" do
      tag = Nero::KeyringTag.new(backend: :secret_tool, timeout: 0.2)
      allow(tag).to receive(:lookup_command).and_return(%w[sleep 30])
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      expect { load_secret(tag) }.to raise_error(Nero::ParseError, /sleep did not answer within 0.2s/)
      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 5
    end

    it "runs the tool for real: output, stderr and exit status" do
      tag = Nero::KeyringTag.new(backend: :secret_tool)
      allow(tag).to receive(:lookup_command).and_return(["sh", "-c", "echo s3cr3t"])
      expect(load_secret(tag)).to eq("s3cr3t")

      allow(tag).to receive(:lookup_command).and_return(["sh", "-c", "echo out; echo oops >&2; exit 3"])
      expect { load_secret(tag) }.to raise_error(Nero::ParseError, /sh failed \(exit 3\): oops/)
    end
  end

  describe "fallback" do
    samples { |(os, exit)| load_secret(tag_running(os, exit:), "[grimmory, gert, !env [PASSWORD, fallback]]") }

    sample ["linux", 1], "fallback"   # not found
    sample ["linux", 2], "fallback"   # failed
    sample ["mingw32", 0], "fallback" # no backend

    it "is not used when there is an entry" do
      expect(load_secret(tag_running("linux", out: "s3cr3t"), "[grimmory, gert, fallback]")).to eq("s3cr3t")
    end

    it "that is nil is no fallback" do
      expect { load_secret(tag_running("linux", exit: 1), "[grimmory, gert, !env? PASSWORD]") }
        .to raise_error(Nero::ParseError, /no keyring entry/)
    end
  end

  describe "all_optional:" do
    samples { |(os, exit)| load_secret(tag_running(os, exit:), all_optional: true) }

    sample ["linux", 1], nil
    sample ["linux", 2], nil
    sample ["mingw32", 0], nil

    it "still gives the secret when there is one" do
      expect(load_secret(tag_running("linux", out: "s3cr3t"), all_optional: true)).to eq("s3cr3t")
    end

    it "still reports invalid arguments" do
      expect { load_secret(tag_running("linux"), "grimmory", all_optional: true) }.to raise_error(Nero::ParseError, /got 1 argument/)
    end
  end

  describe "backend:" do
    it "a callable replaces the lookup" do
      tag = Nero::KeyringTag.new(backend: ->(service, account) { "#{service}/#{account}" })
      expect(load_secret(tag)).to eq("grimmory/gert")
    end

    it "a callable returning nil or an empty string means not found" do
      [nil, ""].each do |value|
        tag = Nero::KeyringTag.new(backend: ->(*) { value })
        expect { load_secret(tag) }.to raise_error(Nero::ParseError, /no keyring entry for service=grimmory account=gert$/)
        expect(load_secret(tag, "[grimmory, gert, fallback]")).to eq("fallback")
      end
    end

    it "a symbol forces a built-in, whatever the OS" do
      load_secret(tag_running("darwin24", out: "x", backend: :secret_tool))
      expect(@argv.first).to eq("secret-tool")
    end

    it "rejects an unknown one" do
      expect { Nero::KeyringTag.new(backend: :kwallet) }.to raise_error(ArgumentError, /unknown backend :kwallet/)
    end

    it "rejects attributes that are not two names" do
      expect { Nero::KeyringTag.new(attributes: %w[service]) }.to raise_error(ArgumentError, /expects two names/)
    end
  end

  describe 'require "nero/keyring"' do
    it "registers the tag for every parser" do
      allow_any_instance_of(Nero::KeyringTag).to receive(:run).and_return(["s3cr3t", "", status(0)])
      allow_any_instance_of(Nero::KeyringTag).to receive(:host_os).and_return("linux")
      expect(Nero.load("a: !secret/keyring [grimmory, gert]", environ: {})).to eq("a" => "s3cr3t")
    end

    it "runs the block once, after the tag, so add_tag replaces it" do
      calls = 0
      result = Nero.load("a: !secret/keyring [grimmory, gert]", environ: {}) do |nero|
        calls += 1
        nero.add_tag("secret/keyring", ->(args, **) { args.join("/") })
      end
      expect(result).to eq("a" => "grimmory/gert")
      expect(calls).to eq(1)
    end

    # In a subprocess: this process has the tag (and, in the full suite, nero/rails) loaded.
    def ruby(*requires, code)
      lib = File.expand_path("../../lib", __dir__)
      out, status = Open3.capture2e(RbConfig.ruby, "-I", lib, *requires.flat_map { ["-r", _1] }, "-e", code)
      expect(status).to be_success, out
      out
    end

    it "is needed: without it the tag is unknown, with a hint" do
      out = ruby("nero", <<~RUBY)
        puts Nero::Parser.new(environ: {}).parse("a: !secret/keyring [s, a]").errors.map(&:message)
      RUBY
      expect(out.strip).to eq('unknown tag !secret/keyring (not enabled: require "nero/keyring")')
    end

    it "works on its own (it requires nero) and next to nero/rails, in either order" do
      code = <<~RUBY
        calls = 0
        result = Nero.load("a: !secret/keyring [s, a]\\nb: !duration [1, hour]", environ: {}) do |nero|
          calls += 1
          nero.add_tag("secret/keyring", ->(args, **) { args.join("/") })
          nero.add_tag("duration", ->(args, **) { args.join("/") })
        end
        puts result.values, calls
      RUBY
      expected = "s/a\n1/hour\n1\n"
      expect(ruby("nero/keyring", "nero/rails", code)).to eq(expected)
      expect(ruby("nero", "nero/rails", "nero/keyring", code)).to eq(expected)
      expect(ruby("nero/keyring", "puts Nero::Parser.new.instance_variable_get(:@tags).key?('secret/keyring')")).to eq("true\n")
    end
  end
end
