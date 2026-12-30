# Drift

A native remote desktop for iPhone and iPhone Duo that reaches a Mac over Tailscale.

Drift is in active development. This first checkpoint contains the Swift transport, Screen Sharing client, and protocol tests. No hosted account service, analytics, or public internet listener is required.

## Development

Use a Mac with Xcode 27.3. Run the protocol tests with `swift test --package-path Engine`. The optional `REMOTE_CHECK_TUNNEL=1` environment variable also checks that a temporary, non-controlling listener can bind to the Mac’s Tailscale interface.
