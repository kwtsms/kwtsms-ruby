# frozen_string_literal: true

require "net/http"
require "uri"
require "json"
require "time"

module KwtSMS
  BASE_URL = "https://www.kwtsms.com/API/"

  # kwtSMS server runs at GMT+3 (Asia/Kuwait).
  # unix-timestamp values in API responses are server time, not UTC.
  SERVER_TIMEZONE = "Asia/Kuwait (GMT+3)"

  # Build the User-Agent "[app token ]kwtsms-ruby/<VERSION>". The app token is caller input: anything
  # outside printable ASCII is removed (CR/LF would split the header), whitespace runs become "-",
  # leading/trailing "-" are trimmed, and it is cut to 64 characters. Empty means the library token only.
  # added so kwtSMS can count accounts per integration.
  def self.build_user_agent(app_name = "")
    # dashes trimmed by scanning; /\A-+|-+\z/ is quadratic on long "-" runs (CodeQL rb/polynomial-redos)
    app = app_name.to_s.gsub(/[^\x20-\x7e]+/, "").strip.gsub(/\s+/, "-")
    first = 0
    last = app.length
    first += 1 while first < last && app[first] == "-"
    last -= 1 while last > first && app[last - 1] == "-"
    app = app[first...last][0, 64]
    lib = "kwtsms-ruby/#{VERSION}"
    app.empty? ? lib : "#{app} #{lib}"
  end

  # prefer *-exact credit fields
  # Use the decimal *-exact credit fields when the API sends them (accounts with a credit
  # factor above 1.00): the plain key then holds the exact value, the *-exact key is kept.
  # Answers without *-exact keys are returned unchanged.
  def self.prefer_exact(data)
    return data unless data.is_a?(Hash)

    out = data
    %w[available purchased points-charged balance-after].each do |key|
      exact = data["#{key}-exact"]
      next unless exact.is_a?(Numeric)

      out = data.dup if out.equal?(data)
      out[key] = exact
    end
    out
  end

  # A send failed after the request may have reached kwtSMS; it may have been accepted.
  class UnknownOutcomeError < RuntimeError; end

  # The connection for one API call.
  def self.build_http(url)
    http = Net::HTTP.new(url.host, url.port)
    http.use_ssl = true
    http.verify_mode = OpenSSL::SSL::VERIFY_PEER
    http.open_timeout = 15
    http.read_timeout = 15
    # never repeat a request behind the caller's back
    http.max_retries = 0
    http
  end
  private_class_method :build_http

  # POST to a kwtSMS REST/JSON API endpoint.
  #
  # Always sets Content-Type and Accept: application/json.
  # Strips password from log entry.
  # Returns parsed JSON hash.
  # Raises RuntimeError on network / HTTP / parse failure. For "send" it is an
  # UnknownOutcomeError when the message may have been accepted.
  # user_agent parameter added, sent on every call.
  def self.api_request(endpoint, payload, log_file = "", user_agent = nil)
    url = URI.parse("#{BASE_URL}#{endpoint}/")

    safe_payload = payload.transform_keys(&:to_s).each_with_object({}) do |(k, v), h|
      h[k] = k == "password" ? "***" : v
    end

    log_entry = {
      "ts" => Time.now.utc.iso8601,
      "endpoint" => endpoint,
      "request" => safe_payload,
      "response" => nil,
      "ok" => false,
      "error" => nil
    }

    http = build_http(url)
    request = Net::HTTP::Post.new(url.path)
    request["Content-Type"] = "application/json"
    request["Accept"] = "application/json"
    request["User-Agent"] = user_agent || build_user_agent # kwtsms-ruby/<version>
    # one request per connection
    request["Connection"] = "close"
    request.body = JSON.generate(payload)

    # A failed send is in doubt only once the connection is open. Other calls raise as they always did.
    unknown = endpoint == "send" ? UnknownOutcomeError : RuntimeError
    connected = false
    begin
      response = http.start do |conn|
        connected = true
        conn.request(request)
      end
    rescue StandardError => e
      case e
      when Net::OpenTimeout, Net::ReadTimeout
        err = "Network error: connection timed out"
      when SocketError, Errno::ECONNREFUSED, Errno::EHOSTUNREACH, Errno::ENETUNREACH,
           Errno::ECONNRESET, Errno::EPIPE, OpenSSL::SSL::SSLError, IOError
        err = "Network error: #{e.message}"
      else
        raise unless endpoint == "send"

        err = "Network error: #{e.message}"
      end
      log_entry["error"] = err
      write_log(log_file, log_entry)
      raise (connected && !e.is_a?(Net::OpenTimeout) ? unknown : RuntimeError), err
    end

    status = response.code.to_i
    begin
      data = JSON.parse(response.body.to_s)
      raise JSON::ParserError, "not a JSON object" if endpoint == "send" && !data.is_a?(Hash)
    rescue JSON::ParserError => e
      err = "Invalid JSON response: #{e.message}"
      log_entry["error"] = err
      write_log(log_file, log_entry)
      raise unknown, err
    end

    log_entry["response"] = data
    log_entry["ok"] = data["result"] == "OK"
    write_log(log_file, log_entry)

    # A redirect, a null result or a server error without an ERR code is no verdict on a send.
    if endpoint == "send"
      refused = data["result"] != "OK" && data["code"].to_s.start_with?("ERR")
      null_result = data.key?("result") && data["result"].nil?
      if status.between?(300, 399) || null_result || (status >= 500 && !refused)
        raise UnknownOutcomeError, "No clear result in response (HTTP #{status})"
      end
    end

    # A send answer that says neither OK nor why it failed tells nothing about the message.
    if endpoint == "send" && data["result"] != "OK"
      if data["code"].to_s.start_with?("ERR")
        data["result"] = "ERROR"
      elsif data["result"] != "ERROR"
        raise UnknownOutcomeError, "No result in response (HTTP #{status})"
      end
    end

    # For HTTP errors (4xx/5xx), kwtSMS returns JSON error details in the body.
    # If we successfully parsed the JSON, return it like a normal response.
    prefer_exact(data) # prefer *-exact credit fields
  end
end
