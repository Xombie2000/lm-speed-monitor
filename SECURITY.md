# Security Policy

## Supported versions

Security fixes are applied to the latest release on the default branch.

## Reporting a vulnerability

Please use GitHub's private security-advisory reporting feature rather than a public issue. Include reproduction steps, affected versions, and the expected impact. Do not include private prompts, model output, credentials, or unrelated local files.

## Security model

LM Speed Monitor:

- Discovers and executes a local `lms` binary selected from known locations and the user's shell path.
- Starts only read-only `lms log stream` and `lms ps --json` operations.
- Does not run downloaded code or shell-interpolate model output.
- Does not persist prompts or generated text.
- Uses no analytics, telemetry, cloud service, or external network request.
- Stores numeric history locally in the app's `UserDefaults` domain.

The app is intentionally not sandboxed because a sandboxed app cannot freely discover and execute the user's locally installed `lms` CLI.
