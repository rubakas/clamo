# frozen_string_literal: true

require "json"

module Clamo
  # JSON-RPC 2.0 request dispatcher. All public methods on the target +object+
  # become callable JSON-RPC methods.
  #
  # Three entry points, from highest to lowest level:
  # - handle_json — JSON string in, JSON string out
  # - dispatch_json — JSON string in, parsed Hash out
  # - dispatch — parsed Hash in, parsed Hash out
  #
  # == Example
  #
  #   Clamo::Server.handle_json(
  #     request: '{"jsonrpc":"2.0","method":"add","params":[1,2],"id":1}',
  #     object:  MyService
  #   )
  #   # => '{"jsonrpc":"2.0","result":3,"id":1}'
  module Server
    # +serialize+ is set by #handle_json: successful results are encoded to JSON
    # as soon as they are produced, so an unencodable result fails only its own
    # request (see #serialize_result).
    Config = Data.define(:on_error, :serialize)

    class << self
      # Global error callback. Called with +(exception, method, params)+ whenever
      # a dispatched method raises. Fires for both requests and notifications.
      attr_accessor :on_error

      # JSON string in, JSON string out. The primary entry point for HTTP/socket
      # integrations. Returns +nil+ for notifications (no response expected).
      #
      #   Clamo::Server.handle_json(request: body, object: MyService)
      #
      # A result that cannot be encoded as JSON (NaN, circular structures, ...)
      # becomes an Internal error (-32603) for that request alone, and is
      # reported through +on_error+. Other responses in a batch are unaffected.
      #
      # Accepts the same options as #dispatch.
      def handle_json(request:, object:, on_error: self.on_error, **)
        config = Config.new(on_error: on_error, serialize: true)
        render_json(dispatch_json_with(request: request, object: object, config: config, **))
      end

      alias handle handle_json

      # JSON string in, parsed response Hash out. Parses the JSON and delegates
      # to #dispatch. Returns a Hash (or Array of Hashes for batches), or +nil+
      # for notifications.
      #
      #   Clamo::Server.dispatch_json(request: json_string, object: MyService)
      #
      # Accepts the same options as #dispatch.
      def dispatch_json(request:, object:, on_error: self.on_error, **)
        config = Config.new(on_error: on_error, serialize: false)
        dispatch_json_with(request: request, object: object, config: config, **)
      end

      alias unparsed_dispatch_to_object dispatch_json

      # Parsed Hash (or Array) in, parsed response Hash out. Validates the
      # request, resolves the method on +object+, checks parameter arity,
      # and dispatches. Returns +nil+ for notifications.
      #
      #   Clamo::Server.dispatch(request: hash_or_array, object: MyService)
      #
      # ==== Options
      # +on_error+:: Error callback for this call, overrides the global on_error.
      # Extra keyword arguments (e.g. +in_threads: 4+) are forwarded to
      # +Parallel.map+ for batch requests and switch batch processing from
      # sequential to parallel. They require the +parallel+ gem; without it the
      # batch still runs sequentially.
      def dispatch(request:, object:,
                   on_error: self.on_error,
                   **)
        raise ArgumentError, "object is required" unless object

        config = Config.new(on_error: on_error, serialize: false)
        dispatch_with(request: request, object: object, config: config, **)
      end

      alias parsed_dispatch_to_object dispatch

      private

      def dispatch_json_with(request:, object:, config:, **)
        raise ArgumentError, "object is required" unless object

        begin
          parsed = JSON.parse(request)
        rescue JSON::JSONError
          return JSONRPC.build_error_response_parse_error
        end

        dispatch_with(request: parsed, object: object, config: config, **)
      end

      def dispatch_with(request:, object:, config:, **)
        request = normalize_request_keys(request)

        response_for(request: request, object: object, config: config, **) do |method, params|
          dispatch_to_ruby(object: object, method: method, params: params)
        end
      end

      # Joins the responses produced under +serialize: true+. Successful results
      # arrive already encoded as Strings; everything else is still a Hash.
      def render_json(response)
        case response
        when nil    then nil
        when String then response
        when Array  then "[#{response.map { |item| item.is_a?(String) ? item : item.to_json }.join(",")}]"
        else response.to_json
        end
      end

      def normalize_request_keys(request)
        case request
        when Hash  then request.transform_keys(&:to_s)
        when Array then request.map { |r| r.is_a?(Hash) ? r.transform_keys(&:to_s) : r }
        else request
        end
      end

      def method_known?(object:, method:)
        name = method.to_sym
        if object.is_a?(Module)
          object.singleton_class.public_method_defined?(name, false)
        else
          singleton_has = object.singleton_class.public_method_defined?(name, false) ||
                          object.singleton_class.protected_method_defined?(name, false) ||
                          object.singleton_class.private_method_defined?(name, false)
          if singleton_has
            object.singleton_class.public_method_defined?(name, false)
          else
            object.class.public_method_defined?(name, false)
          end
        end
      end

      def dispatch_to_ruby(object:, method:, params:)
        case params
        when Array    then object.public_send(method.to_sym, *params)
        when Hash     then object.public_send(method.to_sym, **params.transform_keys(&:to_sym))
        when NilClass then object.public_send(method.to_sym)
        end
      end

      # Extra keyword arguments (**) are forwarded to response_for_batch only,
      # where they become options for Parallel.map (e.g., in_threads: 4) and
      # opt the batch into parallel processing (see #map_batch).
      # For single requests they are silently ignored.
      def response_for(request:, object:, config:, **, &block)
        case request
        when Array
          response_for_batch(request: request, object: object, block: block, config: config, **)
        when Hash
          response_for_single_request(request: request, object: object, block: block, config: config)
        else
          JSONRPC.build_error_response_from(id: nil, descriptor: JSONRPC::ProtocolErrors::INVALID_REQUEST)
        end
      end

      def response_for_single_request(request:, object:, block:, config:)
        error = validate_request_structure(request)
        return error if error

        # Not via a validate_* helper: error_for is nil for notifications, which
        # a caller would read as "valid" and go on to execute the method.
        return error_for(request, JSONRPC::ProtocolErrors::INVALID_PARAMS) unless JSONRPC.proper_params_if_any?(request)

        unless method_known?(object: object, method: request["method"])
          return error_for(request, JSONRPC::ProtocolErrors::METHOD_NOT_FOUND)
        end

        unless params_match_arity?(object: object, method: request["method"], params: request["params"])
          return error_for(request, JSONRPC::ProtocolErrors::INVALID_PARAMS)
        end

        return dispatch_notification(request, block, config) unless request.key?("id")

        dispatch_request(request, block, config)
      end

      def response_for_batch(request:, object:, block:, config:, **opts)
        if request.empty?
          return JSONRPC.build_error_response_from(id: nil, descriptor: JSONRPC::ProtocolErrors::INVALID_REQUEST)
        end

        if request.size == 1
          result = response_for_single_request(request: request.first, object: object, block: block, config: config)
          return result ? [result] : nil
        end

        result = map_batch(request, **opts) do |item|
          response_for_single_request(request: item, object: object, block: block, config: config)
        end.compact
        result.empty? ? nil : result
      end

      # Parallelism is opt-in: without options the batch runs in order in the
      # calling process and thread. Parallel.map's own default is to fork one
      # process per core, where a service method's state changes and on_error
      # calls would be lost to the parent.
      def map_batch(items, **opts, &)
        return items.map(&) if opts.empty? || !parallel_available?

        Parallel.map(items, **opts, &)
      end

      # Only the require is guarded: a LoadError raised by a service method while
      # the batch runs must propagate, not trigger a serial replay of the batch.
      def parallel_available?
        require "parallel"
        true
      rescue LoadError
        false
      end

      def error_for(request, descriptor)
        return unless request.key?("id")

        JSONRPC.build_error_response_from(id: request["id"], descriptor: descriptor)
      end

      def validate_request_structure(request)
        return if JSONRPC.valid_request?(request)

        # The id is echoed only when it is itself valid; otherwise the spec
        # requires null.
        id = request["id"] if request.is_a?(Hash)
        id = nil unless JSONRPC.valid_id?(id)

        JSONRPC.build_error_response_from(id: id, descriptor: JSONRPC::ProtocolErrors::INVALID_REQUEST)
      end

      def dispatch_notification(request, block, config)
        method = request["method"]
        params = request["params"]
        block.yield(method, params)
        nil
      rescue StandardError => e
        config.on_error&.call(e, method, params)
        nil
      end

      def dispatch_request(request, block, config)
        method = request["method"]
        params = request["params"]
        result = block.yield(method, params)
        serialize_result(JSONRPC.build_result_response(id: request["id"], result: result), method, params, config)
      rescue StandardError => e
        config.on_error&.call(e, method, params)
        JSONRPC.build_error_response_from(id: request["id"], descriptor: JSONRPC::ProtocolErrors::SERVER_ERROR)
      end

      # Encodes the response here rather than in #handle_json, where the method
      # and params needed for +on_error+ are no longer known. Kept outside the
      # dispatch rescue so a service method raising a JSON error is still a
      # Server error, not an Internal error.
      def serialize_result(response, method, params, config)
        return response unless config.serialize

        response.to_json
      rescue JSON::JSONError => e
        config.on_error&.call(e, method, params)
        JSONRPC.build_error_response_from(id: response["id"], descriptor: JSONRPC::ProtocolErrors::INTERNAL_ERROR)
      end

      def params_match_arity?(object:, method:, params:)
        ruby_method = resolve_method(object, method)
        return true unless ruby_method

        parameters = ruby_method.parameters

        case params
        when Array then array_params_match?(parameters, params.size)
        when Hash  then hash_params_match?(parameters, params.keys.map(&:to_sym))
        when nil   then nil_params_match?(parameters)
        else true
        end
      end

      def resolve_method(object, method_name)
        object.method(method_name.to_sym)
      rescue NameError
        nil
      end

      def array_params_match?(parameters, count)
        by_type = parameters.group_by(&:first)

        return false if by_type.key?(:keyreq)

        required = by_type.fetch(:req, []).size
        return count >= required if by_type.key?(:rest)

        count.between?(required, required + by_type.fetch(:opt, []).size)
      end

      def hash_params_match?(parameters, keys)
        by_type = parameters.group_by(&:first)
        required = by_type.fetch(:keyreq, []).map(&:last)
        allowed = required + by_type.fetch(:key, []).map(&:last)

        return false if by_type.key?(:req)
        return false unless (required - keys).empty?

        by_type.key?(:keyrest) || (keys - allowed).empty?
      end

      def nil_params_match?(parameters)
        by_type = parameters.group_by(&:first)

        by_type.fetch(:req, []).empty? && !by_type.key?(:keyreq)
      end
    end
  end
end
