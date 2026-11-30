# Clamo

> [!WARNING]
> **Clamo is no longer maintained. Use [ultimate_json_rpc](https://github.com/rubakas/ultimate_json_rpc) instead.**
>
> This repository is archived. 1.0.2 is the last release. It stays on RubyGems and keeps working, but it will get no fixes.
>
> The two gems are not drop-in compatible. Clamo takes the object on every call and dispatches to any of its public methods. ultimate_json_rpc calls only the methods you registered on a server beforehand:
>
> ```ruby
> # Clamo
> Clamo::Server.handle_json(request: json, object: MyService)
>
> # ultimate_json_rpc
> SERVER = UltimateJsonRpc::Server.new.expose(MyService)
> SERVER.handle(json)
> ```

[![CI](https://github.com/rubakas/clamo/actions/workflows/main.yml/badge.svg)](https://github.com/rubakas/clamo/actions/workflows/main.yml)
[![Gem Version](https://badge.fury.io/rb/clamo.svg)](https://badge.fury.io/rb/clamo)
[![Ruby](https://img.shields.io/badge/ruby-%3E%3D%203.3-ruby.svg)](https://www.ruby-lang.org)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](https://opensource.org/licenses/MIT)
[![JSON-RPC 2.0](https://img.shields.io/badge/JSON--RPC-2.0-orange.svg)](https://www.jsonrpc.org/specification)

A Ruby implementation of [JSON-RPC 2.0](https://www.jsonrpc.org/specification) designed for simplicity and compliance with the specification. Expose any Ruby module or class as a JSON-RPC service with minimal effort — just point Clamo at your object and its public methods become callable.

JSON-RPC 2.0 is the transport protocol behind [MCP](https://modelcontextprotocol.io/) and [LSP](https://microsoft.github.io/language-server-protocol/) — Clamo makes it easy to build spec-compliant services in Ruby.

## Table of Contents

- [Installation](#installation)
- [Usage](#usage)
  - [Basic Usage](#basic-usage)
  - [Batch Requests](#batch-requests)
  - [Notifications](#notifications)
- [Error Handling](#error-handling)
- [Configuration](#configuration)
  - [Error Callback](#error-callback)
  - [Per-Call Configuration](#per-call-configuration)
- [Advanced Features](#advanced-features)
  - [Parallel Processing](#parallel-processing)
  - [Building JSON-RPC Requests](#building-json-rpc-requests)
- [Roadmap](#roadmap)
- [Development](#development)
- [Contributing](#contributing)
- [License](#license)

## Installation

Add to your Gemfile:

```ruby
gem "clamo"
```

Or install directly:

```
gem install clamo
```

## Usage

### Basic Usage

```ruby
require 'clamo'

# Define a service object with methods you want to expose
module MyService
  def self.add(a, b)
    a + b
  end

  def self.subtract(a:, b:)
    a - b
  end

  # Private methods won't be accessible via JSON-RPC
  private_class_method def self.internal_method
    # This won't be exposed
  end
end

# JSON string in, JSON string out — the primary entry point for HTTP/socket integrations.
# Returns nil for notifications (no response expected).
json_response = Clamo::Server.handle_json(
  request: '{"jsonrpc": "2.0", "method": "add", "params": [1, 2], "id": 1}',
  object: MyService
)
# => '{"jsonrpc":"2.0","result":3,"id":1}'
```

If you need the parsed hash instead of a JSON string, use the lower-level methods directly or via their shorter aliases:

```ruby
# From a JSON string
response = Clamo::Server.dispatch_json(
  request: '{"jsonrpc": "2.0", "method": "add", "params": [1, 2], "id": 1}',
  object: MyService
)
# => {"jsonrpc" => "2.0", "result" => 3, "id" => 1}

# From a pre-parsed hash
response = Clamo::Server.dispatch(
  request: { "jsonrpc" => "2.0", "method" => "add", "params" => [1, 2], "id" => 1 },
  object: MyService
)
```

The longer names `parsed_dispatch_to_object`, `unparsed_dispatch_to_object`, and `handle` still work as deprecated aliases.

Both positional (`[1, 2]`) and named (`{"a": 5, "b": 3}`) parameters are supported — they map to positional and keyword arguments on the Ruby method respectively.

### Batch Requests

Clamo handles batch requests automatically:

```ruby
batch_request = <<~JSON
[
  {"jsonrpc": "2.0", "method": "add", "params": [1, 2], "id": 1},
  {"jsonrpc": "2.0", "method": "subtract", "params": {"a": 5, "b": 3}, "id": 2}
]
JSON

batch_response = Clamo::Server.dispatch_json(
  request: batch_request,
  object: MyService
)

puts batch_response
# => [{"jsonrpc" => "2.0", "result" => 3, "id" => 1}, {"jsonrpc" => "2.0", "result" => 2, "id" => 2}]
```

### Notifications

Notifications are requests without an ID field. They don't produce a response:

```ruby
notification = '{"jsonrpc": "2.0", "method": "add", "params": [1, 2]}'
response = Clamo::Server.dispatch_json(
  request: notification,
  object: MyService
)

puts response
# => nil
```

## Error Handling

Clamo follows the JSON-RPC 2.0 specification for error handling:

| Error Code | Message          | Description                                          |
|------------|------------------|------------------------------------------------------|
| -32700     | Parse error      | Invalid JSON was received                            |
| -32600     | Invalid request  | The JSON sent is not a valid Request object          |
| -32601     | Method not found | The method does not exist / is not available         |
| -32602     | Invalid params   | Invalid method parameter(s) or arity mismatch        |
| -32603     | Internal error   | Internal JSON-RPC error                              |
| -32000     | Server error     | Exception raised by dispatched method                |

Parameter arity is validated before dispatch. If the number of positional arguments or keyword arguments doesn't match the Ruby method signature, a `-32602 Invalid params` error is returned.

## Configuration

### Error Callback

Errors during dispatch are reported through `on_error`, which is called for both requests and notifications. Notifications are silent by default (no response is sent to the client, but `on_error` still fires); requests return a generic `-32000 Server error` without leaking exception details. Use `on_error` to capture the full exception for logging:

```ruby
Clamo::Server.on_error = ->(exception, method, params) {
  Rails.logger.error("#{method} failed: #{exception.message}")
}
```

### Per-Call Configuration

Configuration can be overridden per-call. Module-level settings serve as defaults:

```ruby
Clamo::Server.handle_json(
  request: body,
  object: MyService,
  on_error: ->(e, method, params) { MyLogger.error(e) }
)
```

Per-call config is snapshotted at the start of each dispatch, so concurrent mutations to module-level settings cannot affect in-flight requests.

## Advanced Features

### Parallel Processing

Batch requests are processed sequentially, in order, in the calling process and thread. Parallel processing is opt-in: add the [parallel](https://github.com/grosser/parallel) gem to your bundle and pass any `Parallel.map` option to switch it on:

```ruby
Clamo::Server.dispatch(
  request: batch_request,
  object: MyService,
  in_threads: 4  # Any Parallel.map option enables parallel processing
)
```

Prefer `in_threads:`. With `in_processes:` each request runs in a forked child, so changes a method makes to in-memory state and calls to `on_error` do not reach the parent process, and results must be Marshal-able. If options are passed but `parallel` is not installed, the batch still runs sequentially.

### Building JSON-RPC Requests

Clamo provides utilities for building JSON-RPC requests:

```ruby
request = Clamo::JSONRPC.build_request(
  method: "add",
  params: [1, 2],
  id: 1
)

puts request
# => {"jsonrpc" => "2.0", "method" => "add", "params" => [1, 2], "id" => 1}
```

## Roadmap

- [x] Per-call configuration
- [ ] Method metadata caching
- [ ] Method allowlists/denylists
- [ ] Observability and logging
- [ ] Profiling
- [ ] Hooks
- [ ] Rack helpers and framework helpers (Rails)
- [ ] Autodoc (Markdown?)
- [ ] Error data builder
- [ ] Schemas
- [ ] Method auto-prefixing (namespace to prefix)
- [ ] Multiple objects (namespace fusion)
- [ ] Context injection
- [ ] More examples

## Development

After checking out the repo, run `bin/setup` to install dependencies. Then, run `rake test` to run the tests. You can also run `bin/console` for an interactive prompt that will allow you to experiment.

To install this gem onto your local machine, run `bundle exec rake install`.

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/rubakas/clamo.

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
