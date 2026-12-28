project := "centerd.xcodeproj"
scheme  := "centerd"
dev_cert_name := "centerd Dev"

# swift-format ships inside the Xcode toolchain; invoke it via xcrun.
swift-format := "xcrun swift-format"

# List available recipes.
default:
    @just --list

# One-time setup: create a local 'centerd Dev' cert so Accessibility persists across rebuilds.
dev-cert:
    #!/usr/bin/env bash
    set -euo pipefail
    keychain="$HOME/Library/Keychains/login.keychain-db"
    if security find-identity -p codesigning "$keychain" 2>/dev/null | grep -Fq "\"{{dev_cert_name}}\""; then
        echo "Certificate '{{dev_cert_name}}' already exists in login keychain."
        exit 0
    fi

    tmp="$(mktemp -d)"
    trap 'rm -f "$tmp/cert.cnf" "$tmp/key.pem" "$tmp/cert.pem" "$tmp/cert.p12" && rmdir "$tmp"' EXIT
    cat > "$tmp/cert.cnf" <<EOF
    [req]
    distinguished_name = dn
    x509_extensions = v3_codesign
    prompt = no

    [dn]
    CN = {{dev_cert_name}}

    [v3_codesign]
    basicConstraints = CA:FALSE
    keyUsage = critical, digitalSignature
    extendedKeyUsage = critical, codeSigning
    EOF

    pass="$(uuidgen)"
    /usr/bin/openssl req -x509 -newkey rsa:2048 -days 3650 -nodes \
        -config "$tmp/cert.cnf" -keyout "$tmp/key.pem" -out "$tmp/cert.pem" 2>/dev/null
    /usr/bin/openssl pkcs12 -export \
        -in "$tmp/cert.pem" -inkey "$tmp/key.pem" -out "$tmp/cert.p12" -passout "pass:$pass"

    security import "$tmp/cert.p12" -k "$keychain" -P "$pass" -T /usr/bin/codesign
    security add-trusted-cert -r trustRoot -p codeSign "$tmp/cert.pem"
    tccutil reset Accessibility com.fefedimoraes.centerd || true
    echo "Created and trusted '{{dev_cert_name}}'. Run 'just run' and grant Accessibility once — future rebuilds will preserve it."

# Build the app (Debug by default; accepts `debug` or `release`, auto-signs with local cert if present).
build config="Debug":
    #!/usr/bin/env bash
    set -euo pipefail
    cfg="{{capitalize(config)}}"
    xcodebuild -project "{{project}}" -scheme "{{scheme}}" -configuration "$cfg" -destination 'platform=macOS' build

    identity="${CENTERD_SIGN_IDENTITY:-}"
    if [[ -z "$identity" ]]; then
        identity="$(security find-identity -p codesigning "$HOME/Library/Keychains/login.keychain-db" 2>/dev/null | awk '!found && /"{{dev_cert_name}}"/ {print $2; found=1}' || true)"
    fi
    if [[ -n "$identity" ]]; then
        products_dir="$(xcodebuild -project "{{project}}" -scheme "{{scheme}}" -configuration "$cfg" -destination 'platform=macOS' -showBuildSettings 2>/dev/null | awk -F ' = ' '!found && /^[[:space:]]*BUILT_PRODUCTS_DIR = / {print $2; found=1}')"
        app_path="${products_dir}/centerd.app"
        if [[ -d "$app_path" ]]; then
            codesign --force --deep --sign "$identity" "$app_path"
        fi
    fi

# Build a Release configuration.
release: (build "Release")

# Build and launch the app (Debug by default; accepts `debug` or `release`).
run config="Debug": (build config)
    #!/usr/bin/env bash
    set -euo pipefail
    cfg="{{capitalize(config)}}"
    products_dir="$(xcodebuild -project "{{project}}" -scheme "{{scheme}}" -configuration "$cfg" -destination 'platform=macOS' -showBuildSettings 2>/dev/null | awk -F ' = ' '!found && /^[[:space:]]*BUILT_PRODUCTS_DIR = / {print $2; found=1}')"
    app_path="${products_dir}/centerd.app"
    if [[ ! -d "$app_path" ]]; then
        echo "error: built app not found at '$app_path'" >&2
        exit 1
    fi
    pkill -x centerd 2>/dev/null || true
    for _ in {1..30}; do
        pgrep -x centerd >/dev/null 2>&1 || break
        sleep 0.1
    done
    open "$app_path"

# Run the unit test suite.
test:
    xcodebuild -project {{project}} -scheme {{scheme}} -configuration Debug -destination 'platform=macOS' test

# Remove build artifacts and DerivedData for this project.
clean:
    xcodebuild -project {{project}} -scheme {{scheme}} clean

# Format all Swift sources in place using the project's .swift-format config.
format:
    {{swift-format}} format --in-place --recursive --configuration .swift-format centerd centerdTests

# Lint all Swift sources without modifying them (fails on violations).
lint:
    {{swift-format}} lint --strict --recursive --configuration .swift-format centerd centerdTests

# Regenerate the app icon set from the SVG sources in icon/.
icon:
    ./icon/generate.sh

# Verify formatting, build, and tests — handy as a pre-commit / CI check.
check: lint build test
