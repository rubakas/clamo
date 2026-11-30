# frozen_string_literal: true

require "test_helper"

class TestServerParallel < Minitest::Test
  include JSONRPCTestHelpers

  def test_batch_dispatches_through_parallel_when_options_given
    require "parallel"

    forwarded = nil
    recorder = lambda do |items, **opts, &block|
      forwarded = opts
      items.map(&block)
    end

    response = stub(Parallel, :map, recorder) do
      Clamo::Server.dispatch(request: two_request_batch, object: TestFixtures::ExampleService, in_threads: 2)
    end

    assert_equal({ in_threads: 2 }, forwarded)
    assert_equal two_request_results, response
  end

  def test_batch_without_options_does_not_use_parallel
    require "parallel"

    refuse = ->(*, **) { flunk "Parallel.map must not be called without parallel options" }

    response = stub(Parallel, :map, refuse) { dispatch(two_request_batch) }

    assert_equal two_request_results, response
  end

  def test_batch_without_options_runs_in_order_in_the_calling_process
    calls = []
    errors = []
    batch = [
      jsonrpc_request(method: "record", params: [1], id: 1),
      jsonrpc_request(method: "fail", id: 2),
      jsonrpc_request(method: "record", params: [2], id: 3)
    ]

    Clamo::Server.dispatch(request: batch, object: recording_service(calls), on_error: ->(e, *) { errors << e.message })

    assert_equal [[1, Process.pid, Thread.current], [2, Process.pid, Thread.current]], calls
    assert_equal ["boom"], errors
  end

  def test_batch_produces_correct_results_via_sequential_fallback
    batch = [
      jsonrpc_request(method: "method_no_params_number", id: 1),
      jsonrpc_request(method: "method_no_params_string", id: 2)
    ]

    fallback = ->(items, **, &block) { items.map(&block) }
    response = stub(Clamo::Server, :map_batch, fallback) do
      dispatch(batch)
    end

    assert_equal 2, response.size
    assert_equal expected_result(id: 1, result: 42), response[0]
    assert_equal expected_result(id: 2, result: "Hello world"), response[1]
  end

  def test_keyword_arguments_forwarded_to_parallel_map
    batch = [
      jsonrpc_request(method: "method_no_params_number", id: 1),
      jsonrpc_request(method: "method_no_params_string", id: 2)
    ]

    response = Clamo::Server.dispatch(
      request: batch,
      object: TestFixtures::ExampleService,
      in_threads: 2
    )

    assert_equal 2, response.size
    assert_equal expected_result(id: 1, result: 42), response[0]
    assert_equal expected_result(id: 2, result: "Hello world"), response[1]
  end

  def test_keyword_arguments_silently_ignored_for_single_request
    request = jsonrpc_request(method: "method_no_params_number", id: 1)

    response = Clamo::Server.dispatch(
      request: request,
      object: TestFixtures::ExampleService,
      in_threads: 2
    )

    assert_equal expected_result(id: 1, result: 42), response
  end

  def test_sequential_fallback_handles_mixed_requests_and_notifications
    batch = [
      jsonrpc_request(method: "method_no_params_number", id: 1),
      jsonrpc_request(method: "method_no_params_string")
    ]

    fallback = ->(items, **, &block) { items.map(&block) }
    response = stub(Clamo::Server, :map_batch, fallback) do
      dispatch(batch)
    end

    assert_equal 1, response.size
    assert_equal expected_result(id: 1, result: 42), response[0]
  end

  def test_service_load_error_does_not_replay_completed_batch_items
    require "parallel"

    calls = []
    service = Object.new
    service.define_singleton_method(:record) { calls << :record }
    service.define_singleton_method(:load_dependency) do
      calls << :load_dependency
      raise LoadError, "missing service dependency"
    end
    batch = [
      jsonrpc_request(method: "record", id: 1),
      jsonrpc_request(method: "load_dependency", id: 2)
    ]

    # Use real Parallel.map, keeping execution ordered and side effects in this process.
    assert_raises(LoadError) do
      Clamo::Server.dispatch(request: batch, object: service, in_processes: 0)
    end

    assert_equal %i[record load_dependency], calls
  end

  private

  def two_request_batch
    [
      jsonrpc_request(method: "method_no_params_number", id: 1),
      jsonrpc_request(method: "method_no_params_string", id: 2)
    ]
  end

  def two_request_results
    [expected_result(id: 1, result: 42), expected_result(id: 2, result: "Hello world")]
  end

  def recording_service(calls)
    Object.new.tap do |service|
      service.define_singleton_method(:record) { |value| calls << [value, Process.pid, Thread.current] }
      service.define_singleton_method(:fail) { raise "boom" }
    end
  end
end
