# frozen_string_literal: true

require_relative "../nero"
require_relative "keyring_tag"

module Nero
  # `require "nero/keyring"` registers !secret/keyring (see KeyringTag) for every parser.
  # Opt-in: it is the one tag that runs a program and reaches outside the process.
  module Keyring
    module ParserExtension
      def initialize(**opts, &block)
        # &nil: the user's block runs once, below, after this tag, so it can replace it.
        super(**opts, &nil)
        add_tag("secret/keyring", Nero::KeyringTag.new)
        block&.call(self)
      end
    end
  end
end

Nero::Parser.prepend(Nero::Keyring::ParserExtension)
