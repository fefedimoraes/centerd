project := "Hither.xcodeproj"
scheme  := "Hither"

# swift-format ships inside the Xcode toolchain; invoke it via xcrun.
swift-format := "xcrun swift-format"

# List available recipes.
default:
    @just --list

# Build the app (Debug by default; pass `config=Release` to override).
build config="Debug":
    xcodebuild -project {{project}} -scheme {{scheme}} -configuration {{config}} -destination 'platform=macOS' build

# Build a Release configuration.
release: (build "Release")

# Remove build artifacts and DerivedData for this project.
clean:
    xcodebuild -project {{project}} -scheme {{scheme}} clean

# Format all Swift sources in place using the project's .swift-format config.
format:
    {{swift-format}} format --in-place --recursive --configuration .swift-format Hither

# Lint all Swift sources without modifying them (fails on violations).
lint:
    {{swift-format}} lint --strict --recursive --configuration .swift-format Hither

# Run the unit test suite (app-hosted, Swift Testing).
test:
    xcodebuild -project {{project}} -scheme {{scheme}} -configuration Debug -destination 'platform=macOS' test

# Regenerate the app icon set from the SVG sources in icon/.
icon:
    ./icon/generate.sh

# Bundle id, used by the dev loop to reset the Accessibility (TCC) grant.
bundle-id := "com.bearforge.hither"

# Build, install to /Applications, and launch — resetting the Accessibility grant first so the
# onboarding flow runs every time (the app is ad-hoc signed, so each rebuild's grant is stale
# anyway; the explicit reset guarantees a clean first-run each cycle). Pass config=Release to test
# the shipping build. This is the inner test loop: `just dev`, grant, verify, repeat.
dev config="Debug": (build config)
    #!/usr/bin/env bash
    set -euo pipefail
    APP=$(find ~/Library/Developer/Xcode/DerivedData -maxdepth 5 -name Hither.app -path '*/{{config}}/*' -print -quit)
    [ -n "$APP" ] || { echo "error: built Hither.app not found for config {{config}}" >&2; exit 1; }
    osascript -e 'tell application "Hither" to quit' 2>/dev/null || true
    pkill -f '/Applications/Hither.app' 2>/dev/null || true
    sleep 1
    rm -rf /Applications/Hither.app
    ditto "$APP" /Applications/Hither.app
    tccutil reset Accessibility {{bundle-id}} || true
    open /Applications/Hither.app
    echo "Launched /Applications/Hither.app — grant Accessibility when onboarding appears."

# Verify formatting, build, and tests — handy as a pre-commit / CI check.
check: lint build test
