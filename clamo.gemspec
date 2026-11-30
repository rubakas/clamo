# frozen_string_literal: true

require_relative "lib/clamo/version"

Gem::Specification.new do |spec|
  spec.name = "clamo"
  spec.version = Clamo::VERSION
  spec.authors = ["Andriy Tyurnikov"]
  spec.email = ["Andriy.Tyurnikov@gmail.com"]
  spec.license = "MIT"

  spec.summary = "No longer maintained: use ultimate_json_rpc. JSON-RPC 2.0 server toolkit for Ruby"
  spec.description = "Clamo is no longer maintained and 1.0.2 is its last release. Use ultimate_json_rpc " \
                     "instead: https://github.com/rubakas/ultimate_json_rpc. " \
                     "Minimal, spec-compliant JSON-RPC 2.0 server for Ruby. Expose any module or class " \
                     "as a JSON-RPC service with request validation, batch processing, and notification support."
  spec.homepage = "https://github.com/rubakas/clamo"
  spec.required_ruby_version = ">= 3.3.0"

  # spec.metadata["allowed_push_host"] = "TODO: Set to your gem server 'https://example.com'"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/main/CHANGELOG.md"

  # Specify which files should be added to the gem when it is released.
  # The `git ls-files -z` loads the files in the RubyGem that have been added into git.
  gemspec = File.basename(__FILE__)
  spec.files = IO.popen(%w[git ls-files -z], chdir: __dir__, err: IO::NULL) do |ls|
    ls.readlines("\x0", chomp: true).reject do |f|
      (f == gemspec) ||
        f.start_with?(*%w[bin/ test/ spec/ features/ .git .github appveyor Gemfile])
    end
  end
  spec.require_paths = ["lib"]

  # Uncomment to register a new dependency of your gem
  # spec.add_dependency "example-gem", "~> 1.0"
  #

  # For more information and examples about making a new gem, check out our
  # guide at: https://bundler.io/guides/creating_gem.html
  spec.metadata["rubygems_mfa_required"] = "true"
end
