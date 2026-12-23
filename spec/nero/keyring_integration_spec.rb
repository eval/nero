# frozen_string_literal: true

require "open3"
require "rbconfig"
require "nero"
require "nero/keyring"

# Against the real keyring of this machine: the macOS Keychain or the Secret Service.
# It adds and removes entries for the service "nero-spec", so it only runs when asked:
#
#   NERO_KEYRING_SPEC=1 bin/rspec spec/nero/keyring_integration_spec.rb
#
# CI runs it on macOS and Linux (the "Keyring" job in .github/workflows/main.yml).
RSpec.describe "!secret/keyring, with a real keyring", if: ENV["NERO_KEYRING_SPEC"] do
  mac = RbConfig::CONFIG["host_os"].include?("darwin")
  service = "nero-spec"

  define_method(:store) do |account, secret|
    _, err, status = if mac
      Open3.capture3("/usr/bin/security", "add-generic-password", "-U", "-s", service, "-a", account, "-w", secret)
    else
      Open3.capture3("secret-tool", "store", "--label=nero spec", "service", service, "account", account, stdin_data: secret)
    end
    raise "could not store #{account}: #{err}" unless status.success?
    (@stored ||= []) << account
  end

  after do
    @stored&.each do |account|
      if mac
        Open3.capture3("/usr/bin/security", "delete-generic-password", "-s", service, "-a", account)
      else
        Open3.capture3("secret-tool", "clear", "service", service, "account", account)
      end
    end
  end

  define_method(:load_secret) do |account, **opts|
    Nero.load("a: !secret/keyring [#{service}, #{account}]", environ: {}, **opts)["a"]
  end

  it "reads a secret" do
    store("plain", "s3cr3t")
    expect(load_secret("plain")).to eq("s3cr3t")
  end

  it "keeps spaces, also at the end" do
    store("spaces", "pass word ")
    expect(load_secret("spaces")).to eq("pass word ")
  end

  it "reads the newest value after an update" do
    store("update", "old")
    store("update", "new")
    expect(load_secret("update")).to eq("new")
  end

  it "reports a missing entry as such, with the command to add it" do
    tool = mac ? "security add-generic-password" : "secret-tool store"
    expect { load_secret("nobody") }
      .to raise_error(Nero::ParseError, /no keyring entry for service=nero-spec account=nobody \(add it with: #{tool}/)
    expect(load_secret("nobody", all_optional: true)).to be_nil
  end

  # macOS only: this is about reading what `security -g` prints. On Linux secret-tool
  # prints the secret as is, and a passwordless (plain-text) gnome-keyring does not keep
  # such secrets: it writes them unescaped, so on re-reading its file a leading space is
  # gone and a secret with a backslash is empty.
  if mac
    it "keeps quotes, backslashes and a leading space" do
      store("quotes", %( say "hi" \\o/ 'x'))
      expect(load_secret("quotes")).to eq(%( say "hi" \\o/ 'x'))
    end

    it "reads a secret of several lines" do
      store("lines", "one\ntwo")
      expect(load_secret("lines")).to eq("one\ntwo")
    end
  end

  it "reads a secret with non-ASCII characters" do
    store("unicode", "pässwörd ✓")
    expect(load_secret("unicode")).to eq("pässwörd ✓")
  end
end
