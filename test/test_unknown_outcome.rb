# frozen_string_literal: true

require_relative "test_helper"
require "socket"
require "timeout"

# Transport cases run against a local TCP server, never the live API.
class TestUnknownOutcome < Minitest::Test
  NUMBER = "96550000001"
  OK_BODY = '{"result":"OK","msg-id":"abc","numbers":1,"points-charged":1,"balance-after":9}'

  def setup
    WebMock.disable!
    @seen = []
    @heads = []
    @threads = []
    @server = TCPServer.new("127.0.0.1", 0)
  end

  def teardown
    @threads.each(&:kill).each(&:join)
    @server.close unless @server.closed?
    WebMock.enable!
  end

  # Point the client's connections at the local server for one block.
  def local(port: @server.addr[1], ssl: false, host: "127.0.0.1")
    original = KwtSMS.method(:build_http)
    silence = $VERBOSE
    $VERBOSE = nil
    KwtSMS.define_singleton_method(:build_http) do |_url|
      http = original.call(URI("https://#{host}:#{port}/"))
      http.use_ssl = ssl
      http.open_timeout = 2
      http.read_timeout = 0.3
      http
    end
    yield
  ensure
    KwtSMS.define_singleton_method(:build_http, original)
    KwtSMS.singleton_class.send(:private, :build_http)
    $VERBOSE = silence
  end

  # Answer each request with what the block returns: a string to write, then close.
  def serve
    server = @server
    @threads << Thread.new do
      loop do
        sock = server.accept
        head = sock.gets("\r\n\r\n").to_s
        @heads << head
        @seen << sock.read(head[/content-length: *(\d+)/i, 1].to_i)
        out = yield(@seen.length, sock)
        sock.write(out) if out
        sock.close
      rescue IOError, SystemCallError
        break if server.closed?
      end
    end
  end

  def http(status, body)
    "HTTP/1.1 #{status} X\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}"
  end

  def client
    KwtSMS::Client.new("u", "p", test_mode: true)
  end

  CASES = {
    "read timeout" => :sleep,
    "closed" => nil,
    "reset" => :reset,
    "closed mid body" => "HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\n{\"res",
    "bad status line" => "garbage\r\n\r\n",
    "500 html" => [500, "<html>"],
    "503 no result" => [503, '{"message":"busy"}'],
    "502 error without code" => [502, '{"result":"ERROR"}'],
    "empty" => [200, ""],
    "non JSON" => [200, "OK"],
    "null" => [200, "null"],
    "array" => [200, "[]"],
    "result less" => [200, "{}"],
    "403 non JSON" => [403, "Forbidden"]
  }.freeze

  CASES.each do |name, answer|
    define_method("test_unknown_#{name.tr(' ', '_')}") do
      serve do |_, sock|
        case answer
        when :sleep
          sleep(1)
          nil
        when :reset
          sock.setsockopt(Socket::SOL_SOCKET, Socket::SO_LINGER, [1, 0].pack("ii"))
          nil
        when Array then http(*answer)
        else answer
        end
      end
      result = local { client.send_sms(NUMBER, "hi") }
      assert_equal "UNKNOWN_OUTCOME", result["code"], result.inspect
      assert_equal "ERROR", result["result"]
      assert_equal KwtSMS::API_ERRORS["UNKNOWN_OUTCOME"], result["action"]
      refute_empty result["description"]
      assert_equal 1, @seen.length, "the send must not be repeated"
    end
  end

  def assert_network_and_ref_freed(sms)
    2.times do
      result = sms.send_sms(NUMBER, "hi", client_ref: "ref")
      assert_equal "NETWORK", result["code"], result.inspect
      assert result["description"].start_with?("Network error: ")
    end
  end

  def test_refused_is_network
    port = @server.addr[1]
    @server.close
    local(port: port) { assert_network_and_ref_freed(client) }
  end

  def test_tls_handshake_failure_is_network
    serve { http(200, OK_BODY) }
    local(ssl: true) { assert_network_and_ref_freed(client) }
  end

  def test_dns_failure_is_network
    local(host: "nowhere.invalid") { assert_network_and_ref_freed(client) }
  end

  def test_connect_timeout_is_network
    WebMock.enable!
    stub_request(:post, "https://www.kwtsms.com/API/send/").to_raise(Net::OpenTimeout)
    assert_network_and_ref_freed(client)
  end

  def test_api_error_stays_with_any_status
    statuses = [200, 403, 500]
    serve { |n, _| http(statuses[n - 1], '{"result":"ERROR","code":"ERR003","description":"bad"}') }
    local do
      statuses.each do
        result = client.send_sms(NUMBER, "hi")
        assert_equal "ERR003", result["code"]
        assert_equal KwtSMS::API_ERRORS["ERR003"], result["action"]
      end
    end
  end

  def test_other_calls_keep_network
    serve { http(500, "<html>") }
    local do
      assert_equal "NETWORK", client.senderids["code"]
      assert_equal "NETWORK", client.coverage["code"]
      assert_equal false, client.verify[0]
    end
  end

  def test_other_calls_raise_as_before
    serve { "garbage\r\n\r\n" }
    local do
      assert_raises(Net::HTTPBadResponse) { client.senderids }
      assert_raises(Net::HTTPBadResponse) { client.verify }
    end
  end

  def test_connection_close_is_sent
    serve { http(200, OK_BODY) }
    local do
      client.send_sms(NUMBER, "hi")
      client.coverage
    end
    assert_equal 2, @heads.grep(/^connection: close\r$/i).length
  end

  def test_bulk_nothing_accepted
    serve { |n, _| n == 1 ? http(200, '{"result":"ERROR","code":"ERR010"}') : http(502, "") }
    numbers = (0...1050).map { |i| format("9655%04d001", i) }
    result = local { client.send_sms(numbers, "hi") }
    assert_equal "ERROR", result["result"]
    assert_equal "UNKNOWN_OUTCOME", result["code"]
    assert_equal KwtSMS::API_ERRORS["UNKNOWN_OUTCOME"], result["action"]
    refute_empty result["description"]
    assert_equal 3, result["errors"].length
  end

  def test_ok_reference_is_not_sent_again
    serve { http(200, OK_BODY) }
    local do
      sms = client
      first = sms.send_sms(NUMBER, "hi", client_ref: "r" * 128)
      again = sms.send_sms([NUMBER, "abc"], "hi", client_ref: "r" * 128)
      assert_equal "OK", first["result"]
      refute first.key?("already_sent")
      refute first.key?("invalid")
      assert_equal true, again["already_sent"]
      assert_equal "abc", again["msg-id"]
      assert_equal 1, again["invalid"].length
      refute_includes @seen.join, "r" * 128
      refute_includes @seen.join, "client_ref"
    end
    assert_equal 1, @seen.length
  end

  def test_unknown_reference_is_kept_and_error_reference_is_freed
    serve do |n, _|
      case n
      when 1 then http(502, "")
      when 2 then http(200, '{"result":"ERROR","code":"ERR010"}')
      else http(200, OK_BODY)
      end
    end
    local do
      sms = client
      2.times { assert_equal "UNKNOWN_OUTCOME", sms.send_sms(NUMBER, "hi", client_ref: "lost")["code"] }
      assert_equal 1, @seen.length
      assert_equal "ERR010", sms.send_sms(NUMBER, "hi", client_ref: "err")["code"]
      assert_equal "OK", sms.send_sms(NUMBER, "hi", client_ref: "err")["result"]
    end
    assert_equal 3, @seen.length
  end

  def test_send_in_progress
    arrived = Queue.new
    release = Queue.new
    slow = lambda do |*|
      arrived << true
      release.pop
      { "result" => "OK", "msg-id" => "abc" }
    end
    sms = client
    KwtSMS.stub(:api_request, slow) do
      first = Thread.new { sms.send_sms(NUMBER, "hi", client_ref: "slow") }
      arrived.pop
      assert_equal "SEND_IN_PROGRESS", sms.send_sms(NUMBER, "hi", client_ref: "slow")["code"]
      release << true
      assert_equal "OK", first.value["result"]
    end
  end

  def test_bad_references_send_nothing
    serve { http(200, OK_BODY) }
    local do
      ["", "x" * 129, 5].each do |ref|
        assert_equal "ERR_INVALID_INPUT", client.send_sms(NUMBER, "hi", client_ref: ref)["code"]
      end
      many = (0...501).map { |i| format("9655%04d001", i) }
      assert_equal "ERR_INVALID_INPUT", client.send_sms(many, "hi", client_ref: "big")["code"]
    end
    assert_empty @seen
  end

  def test_only_last_1000_references_are_kept
    sms = client
    calls = 0
    KwtSMS.stub(:api_request, lambda { |*|
      calls += 1
      { "result" => "OK" }
    }) do
      1001.times { |i| sms.send_sms(NUMBER, "hi", client_ref: "ref-#{i}") }
      assert_equal true, sms.send_sms(NUMBER, "hi", client_ref: "ref-1000")["already_sent"]
      refute sms.send_sms(NUMBER, "hi", client_ref: "ref-0").key?("already_sent")
    end
    assert_equal 1002, calls
  end

  REUSED = {
    "result" => "ERROR",
    "code" => "REFERENCE_REUSED",
    "description" => "This client reference was already used for a different message.",
    "action" => "Use a new reference for each new message."
  }.freeze

  # Stub the API; the block gets a counter of the calls made.
  def counting_api(&block)
    calls = []
    KwtSMS.stub(:api_request, lambda { |*|
      calls << 1
      { "result" => "OK" }
    }) { block.call(calls) }
  end

  def test_finished_reference_with_other_content_is_refused
    counting_api do |calls|
      sms = client
      sms.send_sms(NUMBER, "hi", client_ref: "r1")
      assert_equal REUSED, sms.send_sms(NUMBER, "other code", client_ref: "r1")
      assert_equal REUSED, sms.send_sms("96550000002", "hi", client_ref: "r1")
      assert_equal REUSED, sms.send_sms(NUMBER, "hi", sender: "OTHER", client_ref: "r1")
      sms.instance_variable_set(:@test_mode, false)
      assert_equal REUSED, sms.send_sms(NUMBER, "hi", client_ref: "r1")
      assert_equal 1, calls.length
    end
  end

  def test_number_order_and_duplicates_do_not_matter
    counting_api do |calls|
      sms = client
      sms.send_sms([NUMBER, "96550000002"], "hi", client_ref: "r1")
      again = sms.send_sms(["96550000002", NUMBER, "+#{NUMBER}"], "hi", client_ref: "r1")
      assert_equal true, again["already_sent"]
      assert_equal 1, calls.length
    end
  end

  # Holds the first api_request open until the block is done.
  def with_slow_send(sms)
    arrived = Queue.new
    release = Queue.new
    calls = 0
    answer = lambda do |*|
      calls += 1
      if calls == 1
        arrived << true
        release.pop
      end
      { "result" => "OK" }
    end
    KwtSMS.stub(:api_request, answer) do
      first = Thread.new { sms.send_sms(NUMBER, "hi", client_ref: "slow") }
      arrived.pop
      yield
      release << true
      assert_equal "OK", first.value["result"]
    end
  end

  def test_running_reference_with_other_content_is_refused
    sms = client
    with_slow_send(sms) do
      assert_equal REUSED, sms.send_sms(NUMBER, "other", client_ref: "slow")
    end
  end

  # Also covers growth: the running reference is the oldest entry the whole time.
  def test_limit_never_drops_a_running_reference
    sms = client
    with_slow_send(sms) do
      1005.times { |i| sms.send_sms(NUMBER, "hi", client_ref: "n#{i}") }
      assert_equal "SEND_IN_PROGRESS", sms.send_sms(NUMBER, "hi", client_ref: "slow")["code"]
      assert_equal 1000, sms.instance_variable_get(:@refs).length
    end
  end

  def test_store_grows_when_nothing_is_finished
    sms = client
    release = Queue.new
    arrived = Queue.new
    KwtSMS.stub(:api_request, lambda { |*|
      arrived << true
      release.pop
      { "result" => "OK" }
    }) do
      threads = (0...1002).map do |i|
        thread = Thread.new { sms.send_sms(NUMBER, "hi", client_ref: "p#{i}") }
        arrived.pop
        thread
      end
      assert_equal "SEND_IN_PROGRESS", sms.send_sms(NUMBER, "hi", client_ref: "p0")["code"]
      1002.times { release << true }
      threads.each(&:join)
    end
  end

  # The same reference again after an interrupted send: unknown, nothing sent.
  def assert_kept_unknown(sms)
    result = sms.send_sms(NUMBER, "hi", client_ref: "cut")
    assert_equal "UNKNOWN_OUTCOME", result["code"], result.inspect
    assert_equal KwtSMS::API_ERRORS["UNKNOWN_OUTCOME"], result["action"]
  end

  def test_timeout_during_send_keeps_the_reference
    sms = client
    calls = 0
    KwtSMS.stub(:api_request, lambda { |*|
      calls += 1
      sleep(2) if calls == 1
      { "result" => "OK" }
    }) do
      assert_raises(Timeout::Error) { Timeout.timeout(0.1) { sms.send_sms(NUMBER, "hi", client_ref: "cut") } }
      assert_kept_unknown(sms)
    end
    assert_equal 1, calls
  end

  def test_thread_kill_during_send_keeps_the_reference
    sms = client
    arrived = Queue.new
    calls = 0
    KwtSMS.stub(:api_request, lambda { |*|
      calls += 1
      if calls == 1
        arrived << true
        sleep
      end
      { "result" => "OK" }
    }) do
      thread = Thread.new { sms.send_sms(NUMBER, "hi", client_ref: "cut") }
      arrived.pop
      thread.kill.join
      assert_kept_unknown(sms)
    end
    assert_equal 1, calls
  end

  def test_kill_between_claim_and_send_does_not_leave_it_running
    sms = client
    sms.define_singleton_method(:ref_begin) do |ref, content|
      early = super(ref, content)
      target = Thread.current
      Thread.new { target.kill }.join if early.nil?
      early
    end
    KwtSMS.stub(:api_request, ->(*) { { "result" => "OK" } }) do
      Thread.new { sms.send_sms(NUMBER, "hi", client_ref: "cut") }.join
      assert_kept_unknown(sms)
    end
  end

  def test_replies_that_are_no_verdict
    cases = [
      [300, '{"result":"ERROR","code":"ERR010","description":"x"}'],
      [307, '{"result":"ERROR","code":"ERR010","description":"x"}'],
      [307, '{"result":"OK","msg-id":"m1","numbers":1,"points-charged":1,"balance-after":9}'],
      [200, '{"result":null,"code":"ERR010"}'],
      [500, '{"result":null,"code":"ERR010"}'],
      [200, '{"result":null}'],
      [500, '{"result":"OK","msg-id":"m1","numbers":1,"points-charged":1,"balance-after":9}'],
      [503, '{"result":"ERROR","code":"X1"}'],
    ]
    serve { |n, _| http(*cases[n - 1]) }
    cases.each do |status, body|
      assert_equal "UNKNOWN_OUTCOME", local { client.send_sms(NUMBER, "hi") }["code"], "#{status} #{body}"
    end
  end

  def test_kill_during_ensure_does_not_leave_it_running
    sms = client
    sms.define_singleton_method(:ref_end) do |ref, result|
      target = Thread.current
      Thread.new { target.kill }.join
      super(ref, result)
    end
    arrived = Queue.new
    KwtSMS.stub(:api_request, lambda { |*|
      arrived << true
      sleep
    }) do
      thread = Thread.new do
        Thread.current.report_on_exception = false
        sms.send_sms(NUMBER, "hi", client_ref: "cut")
      end
      arrived.pop
      # a first interrupt ends the send, the kill then lands in the ensure
      thread.raise(ArgumentError)
      begin
        thread.join
      rescue ArgumentError
        # the kill wins when it is not held back
      end
      assert_kept_unknown(sms)
    end
  end

  def test_bulk_lost_batch
    serve { |n, _| n == 2 ? nil : http(200, OK_BODY) }
    numbers = (0...1050).map { |i| format("9655%04d001", i) }
    result = local { client.send_sms(numbers, "hi") }
    assert_equal "PARTIAL", result["result"]
    refute result.key?("code")
    assert_equal [[2, "UNKNOWN_OUTCOME"]], result["errors"].map { |e| [e["batch"], e["code"]] }
    assert_equal 3, @seen.length
  end
end
