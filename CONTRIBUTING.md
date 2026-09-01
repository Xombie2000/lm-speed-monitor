# Contributing

Thanks for helping improve LM Speed Monitor.

## Before opening a pull request

1. Keep the app native to macOS and dependency-free unless a dependency is clearly justified.
2. Preserve event-driven monitoring of LM Studio's real statistics. Do not introduce token-speed estimates based on hardware utilization.
3. Keep all data local and avoid telemetry or external network services.
4. Add or update tests for parser, formatting, reporting, discovery, or reconnect behavior changes.
5. Run `make check` and confirm the release bundle passes code-signature verification.

## Code style

- Prefer small, testable Foundation components for non-UI behavior.
- Keep UI state on the main actor and monitoring work off the main thread.
- Maintain robust parsing across whitespace, field-order, nesting, and numeric-string changes.
- Keep reconnect behavior bounded and avoid aggressive polling.

## Pull requests

Describe the user-facing behavior, the reason for the change, and how it was tested. Include screenshots for visual changes when possible. Do not include models, prompts, generation content, personal configuration, or generated build artifacts.
