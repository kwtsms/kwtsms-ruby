# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed
- A Kuwait number without 965 gets a clear message: add 965 in front.

## [0.7.0] - 2027-01-01

### Changed
- One API call takes up to 500 numbers, before 200. A longer list is split into groups of 500.
- The list of error codes matches the API documentation: ERR005 and ERR034 are gone.

### Fixed
- Bug fixes.
## [0.6.0] - 2026-12-30

### Added
- `UNKNOWN_OUTCOME` result when a send may have reached kwtSMS but the answer was lost. Check your account before you send again.
- `send_sms` takes an optional `client_ref:`, so a repeated call does not send the same message twice. The same reference with other content returns `REFERENCE_REUSED` and sends nothing. A call with a reference and more than 200 numbers is refused. A send stopped by `Timeout.timeout` or `Thread#kill` keeps its reference as unknown.

### Changed
- Message cleaning keeps text such as "1 < 2", and phone numbers with digits other than 0-9, Arabic or Persian are refused.

### Fixed
- Bug fixes.

## [0.5.1] - 2026-12-24

### Changed
- The client writes a log file only when you give it a path. If you want a log, use a full path outside any web folder. A path that you already set in `KWTSMS_LOG_FILE` stays in use. Delete any `kwtsms.log` that an older version left in your project folder.

## [0.5.0] - 2026-12-20

### Added
- Error codes ERR034, ERR035, ERR036, ERR037 (HTTPS required).
- KWTSMS_TEST_MODE also accepts true, yes and on (any case).

### Changed

- Credit values use the exact decimal values when the API sends them.

### Fixed
- Bug fixes.

## [0.4.0] - 2026-11-07

### Added
- Client identifies itself with its name and version; optional `app_name:` keyword.

### Changed
- Package author and license holder are now kwtSMS.
- `send_with_retry` no longer retries by default; `wait_seconds:` keyword added.

## [0.3.1] - 2026-03-15

### Fixed

- Bug fixes.

## [0.3.0] - 2026-03-15

### Added

- Country-specific phone validation (80+ countries).
- Trunk prefix handling.
- README badges and security workflows.

### Changed

- Country-specific validation messages.

### Removed

- Built-in CLI tool (replaced by standalone [kwtsms-cli](https://github.com/kwtsms/kwtsms-cli))

## [0.2.0] - 2026-03-07

### Added

- Raw API example and step-by-step guide.

### Fixed

- Bug fixes.

## [0.1.0] - 2026-03-06

### Added

- Initial release of the kwtsms Ruby gem.
- Full API coverage: verify, balance, send, send with retry, sender IDs, coverage, validate.
- Credentials from environment or `.env` file.
- Phone and message cleaning utilities.
- All kwtSMS error codes mapped to action messages.
- Auto-batching for bulk sends and number deduplication.
- JSONL logging.
- Zero external runtime dependencies.
- Test suite and examples.

[0.3.1]: https://github.com/kwtsms/kwtsms-ruby/releases/tag/v0.3.1
[0.3.0]: https://github.com/kwtsms/kwtsms-ruby/releases/tag/v0.3.0
[0.1.0]: https://github.com/kwtsms/kwtsms-ruby/releases/tag/v0.1.0
