# frozen_string_literal: true

require_relative "test_helper"

class TestBlockedNumbers < Minitest::Test
  URL = "https://www.kwtsms.com/API/send/" # stubbed by WebMock, never contacted
  TEXT = "The number does not accept SMS from kwtSMS. Nothing was charged. Do not send to this number again."
  # Generated range, only ever sent to WebMock.
  MANY = (0..200).map { |i| (96_550_000_100 + i).to_s }
  NUMBER, OTHER = MANY

  def client
    KwtSMS::Client.new("u", "p", test_mode: true)
  end

  def answer(status, body)
    stub_request(:post, URL).to_return(status: status, body: JSON.generate(body))
  end

  def test_all_blocked_is_final
    stub = answer(406, "result" => "ERROR", "code" => "ERR038", "description" => "Blocked.")
    sms = client
    result = sms.send_sms(NUMBER, "hi", client_ref: "ref")
    assert_equal %w[ERROR ERR038 Blocked.], result.values_at("result", "code", "description")
    assert_equal TEXT, result["action"]
    assert_requested stub, times: 1
    # The reference is free: other content with it is sent, not refused as reused.
    assert_equal "ERR038", sms.send_sms(NUMBER, "other", client_ref: "ref")["code"]
    assert_requested stub, times: 2
  end

  def test_blocked_numbers_and_unknown_field_of_ok_answer
    answer(200, "result" => "OK", "msg-id" => "abc", "blocked-numbers" => [OTHER], "new-field" => { "a" => 1 })
    result = client.send_sms([NUMBER, OTHER], "hi")
    assert_equal "OK", result["result"]
    assert_equal [OTHER], result["blocked-numbers"]
  end

  def test_blocked_numbers_of_all_batches_are_joined
    bodies = %w[first second].map do |name|
      { body: JSON.generate("result" => "OK", "msg-id" => name, "blocked-numbers" => [name]) }
    end
    stub_request(:post, URL).to_return(*bodies)
    assert_equal %w[first second], client.send_sms(MANY, "hi")["blocked-numbers"]
  end

  def test_bulk_with_an_unreadable_blocked_list_keeps_the_result
    ["965", 5, { "a" => 1 }, nil].each do |value|
      answer(200, "result" => "OK", "msg-id" => "abc", "blocked-numbers" => value)
      result = client.send_sms(MANY, "hi")
      assert_equal "OK", result["result"]
      refute result.key?("blocked-numbers")
    end
  end

  def test_bulk_without_blocked_numbers_has_no_field
    answer(200, "result" => "OK", "msg-id" => "abc")
    refute client.send_sms(MANY, "hi").key?("blocked-numbers")
  end
end
