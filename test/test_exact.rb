# frozen_string_literal: true

# FILE:      test/test_exact.rb
# CREATED:   2026-12-09 15:39 +03
# TASK:      #2172
# AUTHOR:    M Alhassoun
# WHAT:      Tests that the *-exact credit fields are preferred over the rounded plain fields.
# WHY:       Accounts with a credit factor above 1.00 get rounded integers plus decimal *-exact fields.
# USAGE:     rake test  (or ruby -Itest -Ilib test/test_exact.rb)
# DEPENDS:   minitest, webmock (HTTP stubbed, no network). Single-send tests need KWTSMS_TEST_NUMBER.

require_relative "test_helper"

class TestExactCredits < Minitest::Test
  BAL_URL = "https://www.kwtsms.com/API/balance/"
  SEND_URL = "https://www.kwtsms.com/API/send/"

  def setup
    @client = KwtSMS::Client.new("user", "pass", log_file: "")
  end

  def stub_json(url, body)
    stub_request(:post, url).to_return(
      status: 200, body: body.to_json, headers: { "Content-Type" => "application/json" }
    )
  end

  def test_verify_prefers_available_exact
    stub_json(BAL_URL, { "result" => "OK", "available" => 44, "purchased" => 0,
                         "available-exact" => 44.5, "purchased-exact" => 0 })
    ok, balance, = @client.verify
    assert ok
    assert_in_delta 44.5, balance
    assert_in_delta 44.5, @client.cached_balance
  end

  def test_verify_without_exact_unchanged
    stub_json(BAL_URL, { "result" => "OK", "available" => 44, "purchased" => 100 })
    _, balance, = @client.verify
    assert_in_delta 44.0, balance
    assert_in_delta 100.0, @client.cached_purchased
  end

  def test_single_send_prefers_exact_and_keeps_exact_keys
    stub_json(SEND_URL, { "result" => "OK", "msg-id" => "m1", "numbers" => 1,
                          "points-charged" => 3, "balance-after" => 44,
                          "points-charged-exact" => 2.5, "balance-after-exact" => 44.5 })
    result = @client.send_sms(env_test_number, "Hello")
    assert_in_delta 2.5, result["points-charged"]
    assert_in_delta 44.5, result["balance-after"]
    assert_in_delta 2.5, result["points-charged-exact"]
    assert_in_delta 44.5, @client.cached_balance
  end

  def test_single_send_without_exact_unchanged
    stub_json(SEND_URL, { "result" => "OK", "msg-id" => "m1", "numbers" => 1,
                          "points-charged" => 3, "balance-after" => 44 })
    result = @client.send_sms(env_test_number, "Hello")
    assert_equal 3, result["points-charged"]
    assert_equal 44, result["balance-after"]
    refute result.key?("points-charged-exact")
  end

  def test_bulk_send_prefers_exact
    answers = [
      { "result" => "OK", "msg-id" => "b1", "numbers" => 200, "points-charged" => 3, "balance-after" => 44,
        "points-charged-exact" => 2.5, "balance-after-exact" => 44.5 },
      { "result" => "OK", "msg-id" => "b2", "numbers" => 1, "points-charged" => 1, "balance-after" => 44,
        "points-charged-exact" => 0.5, "balance-after-exact" => 44.0 }
    ]
    stub_request(:post, SEND_URL).to_return(
      answers.map { |a| { status: 200, body: a.to_json, headers: { "Content-Type" => "application/json" } } }
    )
    numbers = (1..201).map { |i| "9659876#{i.to_s.rjust(4, "0")}" }
    @client.stub(:sleep, nil) do
      result = @client.send_sms(numbers, "Bulk")
      assert_equal 3, result["points-charged"]
      assert_in_delta 44.0, result["balance-after"]
    end
  end
end
