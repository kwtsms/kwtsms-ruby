# frozen_string_literal: true

module KwtSMS
  # Maps every kwtSMS error code to a developer-friendly action message.
  # Appended as result["action"] on any ERROR response so callers know what to do.
  API_ERRORS = {
    "ERR001" => "API is disabled on this account. Enable it at kwtsms.com > Account > API.",
    "ERR002" => "A required parameter is missing. Check that username, password, sender, mobile, and message are all provided.",
    "ERR003" => "Wrong API username or password. Check KWTSMS_USERNAME and KWTSMS_PASSWORD. These are your API credentials, not your account mobile number.",
    "ERR004" => "This account does not have API access. Contact kwtSMS support to enable it.",
    "ERR005" => "This account is blocked. Contact kwtSMS support.",
    # placeholder instead of a sample mobile number (it belongs to a real person).
    "ERR006" => "No valid phone numbers. Make sure each number includes the country code (e.g., 965XXXXXXXX for Kuwait, not XXXXXXXX).",
    "ERR007" => "Too many numbers in a single request (maximum 200). Split into smaller batches.",
    "ERR008" => "This sender ID is banned or not found. Sender IDs are case sensitive (\"Kuwait\" is not the same as \"KUWAIT\"). Check your registered sender IDs at kwtsms.com.",
    "ERR009" => "Message is empty. Provide a non-empty message text.",
    "ERR010" => "Account balance is zero. Recharge credits at kwtsms.com.",
    "ERR011" => "Insufficient balance for this send. Buy more credits at kwtsms.com.",
    "ERR012" => "Message is too long (over 7 SMS pages). Shorten your message.",
    "ERR013" => "Send queue is full (1000 messages). Wait a moment and try again.",
    "ERR019" => "No delivery reports found for this message.",
    "ERR020" => "Message ID does not exist. Make sure you saved the msg-id from the send response.",
    "ERR021" => "No delivery report available for this message yet.",
    "ERR022" => "Delivery reports are not ready yet. Try again after 24 hours.",
    "ERR023" => "Unknown delivery report error. Contact kwtSMS support.",
    "ERR024" => "Your IP address is not in the API whitelist. Add it at kwtsms.com > Account > API > IP Lockdown, or disable IP lockdown.",
    "ERR025" => "Invalid phone number. Make sure the number includes the country code (e.g., 965XXXXXXXX for Kuwait, not XXXXXXXX).",
    "ERR026" => "This country is not activated on your account. Contact kwtSMS support to enable the destination country.",
    "ERR027" => "HTML tags are not allowed in the message. Remove any HTML content and try again.",
    # ERR028 text corrected, the window is opt-in and per account (10 s default), never a fixed 15 s.
    "ERR028" => "Sent to the same number too soon. Duplicate SMS protection is on for this account, so the whole request was rejected and nothing was charged. Wait for the account's window (10 seconds by default) before resending.",
    "ERR029" => "Message ID does not exist or is incorrect.",
    "ERR030" => "Message is stuck in the send queue with an error. Delete it at kwtsms.com > Queue to recover credits.",
    "ERR031" => "Message rejected: bad language detected.",
    "ERR032" => "Message rejected: spam detected.",
    "ERR033" => "No active coverage found. Contact kwtSMS support.",
    # ERR034-ERR036 added from the API documentation (#sec-errors).
    "ERR034" => "Your IP is a banned proxy or VPN. Send from a normal connection.",
    "ERR035" => "Daily international SMS limit reached.",
    "ERR036" => "Emoji are not supported.",
    # ERR037 added (HTTPS required).
    "ERR037" => "HTTPS required. Use https://www.kwtsms.com/API/ (HTTPS). Plain http is refused from 2027-01-01.",
    "ERR038" => "The number does not accept SMS from kwtSMS. Nothing was charged. Do not send to this number again.",
    "ERR_INVALID_INPUT" => "One or more phone numbers are invalid. See details above.",
    # Codes set by this library, not by the API.
    "UNKNOWN_OUTCOME" => "The message may have been accepted. Check the Sending Queue or message reports in your kwtSMS account before you send it again.",
    "SEND_IN_PROGRESS" => "Wait for the first send to finish before you use this client_ref again.",
    "REFERENCE_REUSED" => "Use a new reference for each new message."
  }.freeze

  # Add an "action" field to API error responses with developer-friendly guidance.
  # Returns a new hash. Never mutates the original response.
  # Has no effect on OK responses.
  def self.enrich_error(data)
    return data unless data.is_a?(Hash) && data["result"] == "ERROR"

    code = data["code"].to_s
    if API_ERRORS.key?(code)
      data = data.dup
      data["action"] = API_ERRORS[code]
    end
    data
  end
end
