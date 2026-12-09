# frozen_string_literal: true

module Nero
  # A list with every element coerced to one type.
  #
  #   proxies: !list/ip
  #     - 173.245.48.0/20
  #     - 2400:cb00::/32
  #   proxies: !list/ip [!env/list TRUSTED_PROXIES]            # from the environment
  #   proxies: !list/ip [!env/list TRUSTED_PROXIES, 10.0.0.1]  # ...mixed with literals
  #   ports: !list/integer [!env/list PORTS]
  #
  # A nested list (what !env/list gives) is flattened one level. A nil element (from an
  # optional tag, like !env?/list of a variable that is not set) is skipped. A scalar is a
  # list of one.
  class ListTag < BaseTag
    # coerce: called with a String, as for EnvTag; raises ArgumentError or TypeError for a
    #   value it can't coerce.
    # type: the class (or classes) of an element that needs no coercion, e.g. an Integer in
    #   `!list/integer [80, "443"]`, or the IPAddr of a nested !ip.
    def initialize(coerce:, type: [])
      @coerce = coerce
      @types = Array(type)
    end

    def resolve(args, context:)
      unless args.is_a?(Array)
        context.add_error("a !list tag expects a sequence or a scalar, got a mapping (#{args.inspect})")
        return
      end

      list = []
      ok = true
      args.flat_map { _1.is_a?(Array) ? _1 : [_1] }.each.with_index(1) do |element, n|
        next if element.nil?

        if @types.any? { element.is_a?(_1) }
          list << element
        elsif element.is_a?(Array) || element.is_a?(Hash)
          context.add_error("list element #{n} must be a scalar, got #{element.inspect}")
          ok = false
        else
          begin
            list << @coerce.call(element.to_s)
          rescue ArgumentError, TypeError => e
            context.add_error("cannot coerce list element #{n} (#{element.inspect}): #{e.message}")
            ok = false
          end
        end
      end
      list if ok
    end
  end
end
