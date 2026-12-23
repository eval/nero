<p align="center">
  <img src="assets/banner.svg" alt="Nero: declarative YAML-tags" width="100%">
</p>

<p align="center">
  <a href="https://badge.fury.io/rb/nero"><img src="https://badge.fury.io/rb/nero.svg" alt="Gem Version"></a>
  <a href="https://eval.github.io/nero/"><img src="https://img.shields.io/badge/docs-API-ff9a3c" alt="API docs"></a>
  <a href="https://rubygems.org/gems/nero"><img src="https://img.shields.io/gem/dt/nero" alt="Downloads"></a>
  <a href="LICENSE.txt"><img src="https://img.shields.io/github/license/eval/nero" alt="License: MIT"></a>
</p>

Nero is a RubyGem that offers declarative YAML-tags to simplify config files, e.g. for requiring and coercion of env-vars.  
Additionally, it allows you to create your own.

**Sample:**

```yaml
development:
  # env-var with default value
  secret: !env [SECRET, "dummy"]

  # optional env-var with coercion
  debug?: !env?/bool DEBUG

production:
  # required env-var (not required during development)
  secret: !env SECRET

  # coercion
  max_threads: !env/integer [MAX_THREADS, 5]

  # refer to other keys
  min_threads: !env/integer [MIN_THREADS, !ref max_threads]

  # build strings
  database_url: !format ["postgres://%s/app", !env DB_HOST]

  # descriptive names
  asset_folder: !path/rails_root public/assets

  # Rails: durations, credentials
  cache_ttl: !duration [2, hours]
  api_key: !credentials [stripe, api_key]
```

## Highlights

* 💎 declarative YAML-tags for e.g. requiring and coercing env-vars
* 🧾 all problems reported at once, not just the first
* 🛠️ add custom tags
* 🛤️ `Rails.application.config_for` drop-in
* 🔑 secrets from the OS keyring (macOS, Linux)
* ♻️ no dependencies

## Installation

Install the gem and add to the application's Gemfile by executing:

```bash
bundle add nero
```

## Usage

> [!WARNING]  
> It's early days - the API and included tags will certainly change. Check the CHANGELOG when upgrading, and [UPGRADING.md](UPGRADING.md) when coming from 0.6.

### loading a config

Given the following config:
```yaml
# config/app.yml
development:
  # env-var with a fallback
  secret: !env [SECRET, "dummy"]
  # nil when DEBUG is not set
  debug?: !env?/bool DEBUG
production:
  # fail-fast on absence of SECRET
  secret: !env SECRET
  # always an integer
  max_threads: !env/integer [MAX_THREADS, 5]
```

Loading this config:

```ruby
# Loading development
Nero.load_file("config/app.yml", root: :development)
# ...and no ENV-vars were provided
#=> {"secret" => "dummy", "debug?" => nil}

# ...with ENV {"DEBUG" => "true"}
#=> {"secret" => "dummy", "debug?" => true}

# Loading production
Nero.load_file("config/app.yml", root: :production)
# ...and no ENV-vars were provided
# raises Nero::ParseError: environment variable SECRET is not set

# ...with ENV {"SECRET" => "s3cr3t", "MAX_THREADS" => "3"}
#=> {"secret" => "s3cr3t", "max_threads" => 3}
```

Nero's entry points behave like their namesakes:

| | Behaves like | Keys | Classes YAML may create |
|---|---|---|---|
| `Nero.load(yaml)`, `Nero.load_file(path)` | `YAML.load`, `YAML.load_file` | strings (`symbolize_names: true` for symbols) | `Symbol` |
| `Nero.config_for(:app, env:)` | `Rails.application.config_for` | symbols | `Symbol`, `Date`, `Time` |

Differences from `YAML.load`: aliases (anchors) are allowed, all problems are reported at once in a `Nero::ParseError` (see `#errors`), and a tag Nero doesn't know is an error instead of being ignored (`unknown tag !env/intger (maybe you meant: !env/integer, !env/int)`). Allow more classes with `permitted_classes:` (this replaces the default list, as in Psych). Arbitrary objects (`!ruby/object:...`) are refused by default, also in `config_for` (Rails' `config_for` uses `YAML.unsafe_load`).

```ruby
# config/app.yml, relative to the current directory (in Rails: Rails.root/config)
Nero.config_for(:app, env: :production)
#=> {secret: "s3cr3t", max_threads: 3}

# Pass the env-vars to use (default: ENV), e.g. in specs
Nero.load_file("config/app.yml", root: :production, environ: {"SECRET" => "s3cr3t"})
#=> {"secret" => "s3cr3t", "max_threads" => 5}
# ...config_for takes the same options
Nero.config_for(:app, env: :production, environ: {"SECRET" => "s3cr3t"})
#=> {secret: "s3cr3t", max_threads: 5}

# Without raising: a Result with value, errors and warnings
result = Nero::Parser.new(root: :production).parse_file("config/app.yml")
result.ok? #=> false
result.errors.map(&:message) #=> ["environment variable SECRET is not set"]
result.value! # raises Nero::ParseError
```

Deprecated usage (e.g. `!ref [a, b]`) still works and prints a warning on stderr, like `[nero] DEPRECATION WARNING: ...`. `Nero::Parser` doesn't print: see `Result#warnings`.

[API Documentation](https://eval.github.io/nero/).

### built-in tags

- `!env KEY`, `!env? KEY`  
  Resp. to fetch or get a value from `ENV`:
  ```yaml
  # required
  secret: !env SECRET
  # optional, with fallback:
  secret: !env [SECRET, "dummy-fallback"]
  # ...or nil
  secret: !env? SECRET
  ```
  An empty (or whitespace-only) variable counts as not set: `SECRET=` is an error for `!env SECRET`, and gives the fallback or `nil` for the other two. A fallback written in the YAML may be empty: `!env [SECRET, ""]`. This is how `${SECRET:-fallback}` works in a shell. It also means an empty variable can't switch off a fallback: to allow "blank to disable", leave the fallback out and use `!env? SENTRY_DSN` (`SENTRY_DSN=` → `nil`).
- `!env/<type> KEY`, `!env?/<type> KEY`  
  Coerce env-values: `env/<type>` is required, `env?/<type>` optional (`nil` when not provided). The types are `integer` (or `int`), `float`, `bool` (or `boolean`), `path` (a [Pathname](https://rubyapi.org/3.4/o/pathname)), `ip` (an [IPAddr](https://rubyapi.org/3.4/o/ipaddr), see `!ip`) and `list`:
  ```yaml
  port: !env/integer [PORT, 3000]
  threads: !env?/integer THREADS # nil when not provided
  threshold: !env/float CUTOFF
  log_dir: !env/path [LOG_DIR, log]
  admin_ip: !env?/ip ADMIN_IP
  ```
  - lists split on commas and strip whitespace (`a.com, b.com` → `["a.com", "b.com"]`). An empty variable is an empty list here (`ALLOWED_HOSTS=` → `[]`), not a missing one. The fallback can be a string or a sequence:
    ```yaml
    allowed_hosts: !env/list [ALLOWED_HOSTS, [localhost, 127.0.0.1]]
    cors_origins: !env?/list CORS_ORIGINS
    ```
    The elements are strings; for a list of another type, wrap it: `!list/ip [!env/list TRUSTED_PROXIES]` (see `!list/<type>`).
  - bools accept `1/y/yes/true/on` and `0/n/no/false/off` (case-insensitive); anything else is an error:
    ```yaml
    # required
    over18: !env/bool OVER18
    # optional, with fallback:
    secure: !env/bool [SECURE, true]
    # ...or nil:
    debug?: !env?/bool DEBUG
    ```
  - The names `env/integer?` etc. (with the `?` at the end) still work, with a deprecation warning, until 0.8.

  > [!TIP]  
  > Set `NERO_ALL_OPTIONAL` to make every env var (and, with Rails, every `!credentials` key) optional: missing values become their fallback or `nil` instead of an error. For tasks that boot the app without needing its config:
  > ```shell
  > $ NERO_ALL_OPTIONAL=1 SECRET_KEY_BASE_DUMMY=1 rails assets:precompile
  > $ NERO_ALL_OPTIONAL=1 rails credentials:edit --environment production
  > ```
  > Or per call: `Nero.load(yaml, all_optional: true)`. The old name `NERO_ENV_ALL_OPTIONAL` still works, with a deprecation warning, until 0.8.
- `!path/git_root`  
  Create a [Pathname](https://rubyapi.org/3.4/o/pathname) relative to the root of the project: the nearest ancestor folder of the yaml-config that contains `.git`.  
  While the root needs to exist, the resulting Pathname doesn't need to.
  ```yaml
  project_root: !path/git_root
  schema: !path/git_root db/schema.rb
  # segments are joined, so other tags can provide them:
  uploads: !path/git_root [storage, !env [TENANT, default]]
  ```
  Segments are relative to the root: a missing (`nil`) or absolute segment is an error, and so is a path leading outside the root (`..`). The result is cleaned: `config/../lib` → `<root>/lib`.  
  With Rails there's also `!path/rails_root` (see [Rails](#rails)).
- `!format` (or `!str/format`)  
  Using Ruby's [format specifications](https://docs.ruby-lang.org/en/master/language/format_specifications_rdoc.html):
  ```yaml
  # template + positional arguments
  smtp_url: !format
    - smtps://%s:%s@smtp.gmail.com
    - !env SMTP_USER
    - !env SMTP_PASS

  # template + named arguments
  smtp_url: !format
    - smtps://%<user>s:%<pass>s@smtp.gmail.com
    - user: !env SMTP_USER
      pass: !env SMTP_PASS

  # as oneliner
  greeting: !format [Hello %<demonyms>s on %<planet>s!, planet: Earth, demonyms: people]
  ```
- `!ip`  
  An [IPAddr](https://rubyapi.org/3.4/o/ipaddr) from an address or CIDR range (IPv4 or IPv6):
  ```yaml
  admin: !ip 10.0.0.1
  office: !ip 192.168.0.0/24
  # a sequence of one, to nest a tag:
  admin_ip: !ip [!env [ADMIN_IP, 127.0.0.1]]
  ```
  Ranges answer `include?`: `config["office"].include?(request.remote_ip)`. For several, see `!list/ip`.
- `!list/<type>`  
  A list with every element coerced to one type. The types are those of `!env/<type>`: `integer` (or `int`), `float`, `bool` (or `boolean`), `path` and `ip`:
  ```yaml
  trusted_proxies: !list/ip
    - 173.245.48.0/20
    - 2400:cb00::/32
  # from the environment: nest !env/list (TRUSTED_PROXIES=173.245.48.0/20,10.0.0.1)
  trusted_proxies: !list/ip [!env/list TRUSTED_PROXIES]
  # ...mixed with literals
  trusted_proxies: !list/ip [!env/list TRUSTED_PROXIES, 10.0.0.1]
  ports: !list/integer [!env/list [PORTS, [80, 443]]]
  ```
  A nested list is flattened one level, and a `nil` element is skipped, so `!list/ip [!env?/list TRUSTED_PROXIES]` is `[]` when the variable is not set. Every element that can't be coerced is reported: `cannot coerce list element 2 ("192.168.0/20"): not a valid IP address or CIDR range`.  
  For other element types, register your own: `nero.add_tag("list/upcase", Nero::ListTag.new(coerce: :upcase.to_proc))`.
- `!ref`  
  Include values from elsewhere:
  ```yaml
  # simple
  min_threads: !env/integer [MIN_THREADS, !ref max_threads]
  max_threads: 5

  # oauth_callback -refs-> base.url -refs-> base.host
  base:
    host: !env HOST
    url: !format [https://%s, !ref base.host]
  oauth_callback: !format
    - '%s/oauth/callback'
    - !ref base.url
  ```
  Paths are relative to the selected root, and must exist (`unknown ref ...` otherwise). So with `root: :prod` this doesn't work:
  ```yaml
  dev:
    max_threads: 5
  prod:
    max_threads: !env/integer [MAX_THREADS, !ref dev.max_threads]
  ```
  Use an anchor instead (`max_threads: &max_threads 5` and `*max_threads`).  
  The form `!ref [base, url]` still works, with a deprecation warning, until 0.8.

### Rails

In a Rails app (when Nero is required after Rails, as Bundler does) `nero/rails` is loaded. Elsewhere: `require "nero/rails"`. This makes `Nero.config_for` look in `Rails.root/config` with `env:` defaulting to `Rails.env`:

```ruby
# config/application.rb
config.x.app = Nero.config_for(:app)
```

...and adds these tags:

- `!credentials`  
  A value from `Rails.application.credentials`. For nested keys, use a sequence:
  ```yaml
  secret_key_base: !credentials secret_key_base
  stripe_key: !credentials [stripe, api_key]
  ```
  A missing or empty credential is an error (`nil` with `NERO_ALL_OPTIONAL`): `stripe: {api_key: ""}` stops the boot instead of handing your code an empty key. Only strings are checked; `false` and `0` are values.
- `!path/rails_root`  
  Like `!path/git_root`, with the folder containing `config.ru` as root:
  ```yaml
  asset_folder: !path/rails_root public/assets
  ```
- `!duration`  
  An `ActiveSupport::Duration` from an amount and a unit (`seconds`, `minutes`, `hours`, `days`, `weeks`, `months` or `years`):
  ```yaml
  cache_ttl: !duration [2, hours]
  session_timeout: !duration [!env/integer [SESSION_MINUTES, 30], minutes]
  ```
- `!str/inquirer`  
  An `ActiveSupport::StringInquirer`, like `Rails.env`:
  ```yaml
  stage: !str/inquirer [!env [STAGE, beta]]
  # config[:stage].beta? #=> true
  ```

### secrets from the OS keyring

For a CLI or a script on your own machine: keep the password out of the config file and in the keyring of the OS. Opt-in, as it is the one tag that runs a program:

```ruby
require "nero/keyring"   # or in the Gemfile: gem "nero", require: "nero/keyring"

Nero.load_file(File.expand_path("~/.config/app/config.yml"))
```

- `!secret/keyring`  
  The secret stored for a service and an account:
  ```yaml
  grimmory:
    url: https://grimmory.example.com
    username: gert
    password: !secret/keyring [grimmory, gert]   # [service, account]
    # ...or without repeating the username:
    password: !secret/keyring [grimmory, !ref grimmory.username]
    # ...with a fallback, so the same file works where there is no keyring (CI, a container):
    password: !secret/keyring [grimmory, gert, !env? GRIMMORY_PASSWORD]
  ```
  A missing entry is an error that names the command to add it; with a fallback it is the fallback, and with `NERO_ALL_OPTIONAL` (or `all_optional: true`) it is `nil`, e.g. for a task that prints the config without needing the password. The same goes for a keyring that can't be asked: tool not installed, an OS without one, or no answer within the timeout.

  | | macOS (Keychain) | Linux, BSD (Secret Service: gnome-keyring, KWallet, KeePassXC) |
  |---|---|---|
  | reads with | `security find-generic-password -s <service> -a <account> -g` | `secret-tool lookup service <service> account <account>` |
  | add an entry | `security add-generic-password -U -s grimmory -a gert -w` | `secret-tool store --label=Grimmory service grimmory account gert` |

  Both commands to add an entry ask for the secret, so it stays out of your shell history. Good to know:
  - It is as safe as your keyring: any program running as you can read the entry, like the file it replaces. What you gain is a config file without a secret in it.
  - Linux: `secret-tool` comes with libsecret and needs your desktop session (its D-Bus), so not a system service or a bare ssh session. An entry is found by its attribute names: one stored by a tool that names them differently (Python's `keyring` and go-keyring use `service`/`username`) needs `attributes:`, see below.
  - Linux, a gnome-keyring without a password (as set up by some distributions): it keeps secrets in a plain-text file, and loses a leading space or a secret with a backslash in it. Check with `secret-tool lookup` a while after storing such a secret.
  - macOS: reading an entry another app created may open an "allow access" dialog; one added with `security` doesn't.
  - Windows: no backend, bring your own (see below).
  - Nested tags resolve before the tag they are in, so put the keyring on the outside: `!env [PASSWORD, !secret/keyring [grimmory, gert]]` asks the keyring even when `PASSWORD` is set.

  **Seeding it from a password manager**  
  Let 1Password or Bitwarden stay the source of truth and copy the one secret into the keyring; reading the keyring takes milliseconds and needs no unlocked vault. The same line refreshes it after a password change:
  ```sh
  # Linux: secret-tool reads the secret from stdin
  op read "op://Private/Grimmory/password" \
    | secret-tool store --label=Grimmory service grimmory account gert
  bw get password Grimmory \
    | secret-tool store --label=Grimmory service grimmory account gert

  # macOS: security has no stdin form, so the secret is briefly visible in the process list
  security add-generic-password -U -s grimmory -a gert -w "$(op read 'op://Private/Grimmory/password')"
  security add-generic-password -U -s grimmory -a gert -w "$(bw get password Grimmory)"
  ```

  **Options**  
  Register the tag yourself to change them (your block runs after the require, so this replaces the default one):
  ```ruby
  Nero.load_file(path) do |nero|
    # Linux: the attribute names to look up (default: service, account)
    nero.add_tag("secret/keyring", Nero::KeyringTag.new(attributes: %w[service username]))
    # seconds to wait for the keyring, e.g. when it is locked (default: 5, nil: forever)
    nero.add_tag("secret/keyring", Nero::KeyringTag.new(timeout: 30))
    # force a backend (:security or :secret_tool), or bring your own:
    # anything that takes (service, account) and returns the secret, or nil when there is none
    nero.add_tag("secret/keyring", Nero::KeyringTag.new(backend: ->(service, account) {
      out, status = Open3.capture2("pass", "show", "#{service}/#{account}")
      out.lines.first&.chomp if status.success?
    }))
  end
  ```

### custom tags

Pass a block to `Nero.load`, `Nero.load_file`, `Nero.config_for` or `Nero::Parser.new` and register tags with `add_tag(name, tag)`. Built-in tags with the same name are replaced.

Any other `!tag` is a parse error (`unknown tag !str/fromat`): a typo or a tag you forgot to register never silently passes through as a plain value. YAML's own `!!str`, `!!binary` etc. are fine; Psych's `!ruby/...` shorthands are not supported.

A tag is anything that responds to `resolve(args, context:)`:
- `args` is what follows the tag in YAML: an Array for a scalar or sequence, a Hash for a mapping. Nested tags (`!env` etc.) are already resolved.
- `context` gives access to `environ` (the env-vars), `dir` (the folder of the yaml-config) and `add_error(message)`.

There's three ways to create your own tags.

1. **a lambda**
    ```ruby
    Nero.load_file("config/app.yml") do |nero|
      nero.add_tag("upcase", ->(args, context:) {
        # In YAML args are provided as scalar, seq or map:
        #   k: !upcase bar         # args: ["bar"]          => "BAR"
        #   k: !upcase [foo, bar]  # args: ["foo", "bar"]   => "FOO BAR"
        #   k: !upcase             # args: {"bar" => "baz"} => {"bar" => "BAZ"}
        #     bar: baz             #   (keys are strings, or symbols with config_for)
        case args
        when Hash then args.transform_values(&:upcase)
        else args.join(" ").upcase
        end
      })
    end
    ```
    Though a tag might just need one argument (ie scalar), it's helpful to accept a seq as it allows for nesting:
    ```yaml
    a: !upcase foo               # scalar suffices
    b: !upcase [!env [FOO, foo]] # ...but nesting a tag needs a seq
    ```
1. **re-use an existing tag-class**  
   Add an existing tag under a better fitting name, or use its options for simple customizations:
    ```ruby
    Nero.load_file("config/app.yml") do |nero|
      # Alias for path/git_root:
      nero.add_tag("path/project_root", Nero::RootPathTag.new(containing: ".git"))
      # env-tag with custom coercion:
      nero.add_tag("env/upcase", Nero::EnvTag.new(coerce: ->(value) { value.upcase }))
      nero.add_tag("env?/upcase", Nero::EnvTag.new(coerce: ->(value) { value.upcase }, optional: true))
    end
    ```
1. **custom class**  
   ```ruby
   class RotTag < Nero::BaseTag
     CHARS = [*"a".."z", *"A".."Z", *"0".."9"].join

     def initialize(n)
       @n = n
     end

     # Usage in YAML:
     #   secret: !rot/12 some message
     #   very_secret: !rot/10 [!env [MSG, some message]]
     def resolve(args, context:)
       unless args.is_a?(Array) && args.all?(String)
         # Report problems instead of raising: they end up in Nero::ParseError with all other problems.
         context.add_error("!rot expects one or more strings, got #{args.inspect}")
         return
       end

       # String#tr replaces any character from the first collection with the same position in the other:
       args.join.tr(CHARS, CHARS.chars.rotate(@n).join)
     end
   end

   Nero.load_file("config/app.yml") do |nero|
     nero.add_tag("rot/12", RotTag.new(12))
     nero.add_tag("rot/10", RotTag.new(10))
   end
   #=> {"secret" => "EAyq yqEEmsq", "very_secret" => "Cywo woCCkqo"}
   ```

A tag that asks for a secret at the terminal is a few lines. It is not built in: it can't work in an unattended run, and asks on every load.
```ruby
require "io/console"

Nero.load_file("config/app.yml") do |nero|
  # password: !secret/prompt Grimmory password
  nero.add_tag("secret/prompt", ->(args, context:) {
    next if context.all_optional?
    secret = IO.console&.getpass("#{args.first}: ")
    context.add_error("no terminal to ask for #{args.first}") unless secret
    secret
  })
end
```


## Development

```bash
# Setup
bin/setup  # Make sure it exits with code 0

# Run tests
rake

# ...including !secret/keyring against the keyring of your machine (macOS, Linux);
# adds and removes entries for the service "nero-spec"
NERO_KEYRING_SPEC=1 rake
```

Using [mise](https://mise.jdx.dev/) for env-vars is recommended.

### Releasing

1. Update `lib/nero/version.rb`
   ```
   bin/rake 'gem:write_version[0.7.0]'
   # commit&push
   # check CI
   ```
1. Tag
   ```
   gem_push=no bin/rake release
   ```
1. Release workflow from GitHub Actions...
   - ...publishes to RubyGems (with Sigstore attestation)
   - ...creates git GitHub release after successful publish
1. Update `version.rb` for next dev-cycle
   ```
   bin/rake 'gem:write_version[0.8.0.dev]'
   ```

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/eval/nero.

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
