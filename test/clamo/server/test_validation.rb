# frozen_string_literal: true

require "test_helper"

class TestServerValidation < Minitest::Test
  include JSONRPCTestHelpers

  def test_blank_request
    assert_equal invalid_request_response, dispatch({})
  end

  def test_number_request
    assert_equal invalid_request_response, dispatch(1)
  end

  def test_string_request
    assert_equal invalid_request_response, dispatch("")
  end

  def test_invalid_pragma
    assert_equal invalid_request_response(id: 1),
                 dispatch({ "xmlrpc" => "2.0", "method" => "method_one_params_echo", "id" => 1 })
  end

  def test_invalid_pragma_version
    request = { "jsonrpc" => "4.2", "method" => "method_one_params_echo", "params" => "invalid", "id" => 1 }

    assert_equal invalid_request_response(id: 1), dispatch(request)
  end

  def test_invalid_params_type_string
    assert_equal invalid_params_response(id: 1),
                 dispatch(jsonrpc_request(method: "method_one_params_echo", params: "invalid", id: 1))
  end

  def test_invalid_params_type_number
    assert_equal invalid_params_response(id: 1),
                 dispatch(jsonrpc_request(method: "method_one_params_echo", params: 42, id: 1))
  end

  def test_boolean_id_returns_invalid_request_with_null_id
    request = jsonrpc_request(method: "method_no_params_number", id: true)

    assert_equal invalid_request_response, dispatch_raw(request.to_json)
  end

  def test_array_id_returns_invalid_request_with_null_id
    request = jsonrpc_request(method: "method_no_params_number", id: [])

    assert_equal invalid_request_response, dispatch_raw(request.to_json)
  end

  def test_object_id_returns_invalid_request_with_null_id
    request = jsonrpc_request(method: "method_no_params_number", id: {})

    assert_equal invalid_request_response, dispatch_raw(request.to_json)
  end

  def test_unknown_method_request
    assert_equal method_not_found_response(id: 1),
                 dispatch(jsonrpc_request(method: "unknown_method", id: 1))
  end

  def test_unknown_method_notification
    assert_nil dispatch(jsonrpc_request(method: "unknown_method"))
  end

  def test_empty_string_method_returns_method_not_found
    assert_equal method_not_found_response(id: 1),
                 dispatch(jsonrpc_request(method: "", id: 1))
  end

  def test_notification_with_invalid_params_returns_nil
    assert_nil dispatch(jsonrpc_request(method: "method_one_params_echo", params: "invalid"))
  end

  def test_private_method_request_returns_method_not_found
    assert_equal method_not_found_response(id: 1),
                 dispatch(jsonrpc_request(method: "secret_method", id: 1))
  end

  def test_private_method_notification_silently_ignored
    assert_nil dispatch(jsonrpc_request(method: "secret_method"))
  end

  def test_method_that_raises_returns_server_error
    response = dispatch(jsonrpc_request(method: "method_that_raises", id: 1))

    assert_equal server_error_response(id: 1), response
  end

  def test_method_that_raises_calls_on_error
    captured = []
    Clamo::Server.on_error = ->(e, method, _params) { captured << { error: e, method: method } }

    dispatch(jsonrpc_request(method: "method_that_raises", id: 1))

    assert_equal 1, captured.size
    assert_equal "method_that_raises", captured[0][:method]
    assert_equal "something went wrong", captured[0][:error].message
  ensure
    Clamo::Server.on_error = nil
  end

  def test_too_many_params_returns_invalid_params
    response = dispatch(jsonrpc_request(method: "method_no_params_number", params: [1, 2], id: 1))

    assert_equal(-32_602, response["error"]["code"])
  end

  def test_too_few_params_returns_invalid_params
    response = dispatch(jsonrpc_request(method: "method_two_params_add", params: [1], id: 1))

    assert_equal(-32_602, response["error"]["code"])
  end

  def test_arity_mismatch_notification_returns_nil
    assert_nil dispatch(jsonrpc_request(method: "method_two_params_add", params: [1]))
  end
end

class TestServerArgumentValidation < Minitest::Test
  def test_nil_object_raises_argument_error
    assert_raises(ArgumentError) do
      Clamo::Server.dispatch_json(
        request: '{"jsonrpc": "2.0", "method": "test", "id": 1}',
        object: nil
      )
    end
  end

  def test_nil_object_raises_argument_error_for_parsed_dispatch
    assert_raises(ArgumentError) do
      Clamo::Server.dispatch(
        request: { "jsonrpc" => "2.0", "method" => "test", "id" => 1 },
        object: nil
      )
    end
  end

  def test_nil_object_raises_argument_error_for_handle_json
    assert_raises(ArgumentError) do
      Clamo::Server.handle_json(
        request: '{"jsonrpc": "2.0", "method": "test", "id": 1}',
        object: nil
      )
    end
  end
end

class TestServerInstanceMethodShadowing < Minitest::Test
  def test_private_singleton_method_shadowing_public_class_method_returns_method_not_found
    klass = Class.new do
      def public_method
        "from class"
      end
    end
    instance = klass.new
    instance.define_singleton_method(:public_method) { "from singleton" }
    instance.singleton_class.send(:private, :public_method)

    response = Clamo::Server.dispatch(
      request: { "jsonrpc" => "2.0", "method" => "public_method", "id" => 1 },
      object: instance
    )

    assert_equal(-32_601, response["error"]["code"])
  end

  def test_public_singleton_method_over_class_method_works
    klass = Class.new do
      def public_method
        "from class"
      end
    end
    instance = klass.new
    instance.define_singleton_method(:public_method) { "from singleton" }

    response = Clamo::Server.dispatch(
      request: { "jsonrpc" => "2.0", "method" => "public_method", "id" => 1 },
      object: instance
    )

    assert_equal "from singleton", response["result"]
  end
end
