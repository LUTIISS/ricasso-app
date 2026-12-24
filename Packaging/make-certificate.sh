#!/bin/zsh
# Makes the certificate that build.sh signs with. Run once per Mac.
#
# macOS ties permissions to the signature. An ad-hoc signature is new in every build, so every build would ask for all
# permissions again. A certificate of our own keeps them. It is not known to Apple and gives no other rights.
# Whoever has it can make an app that inherits Ricasso's permissions, so it stays out of the repository.
set -euo pipefail

signing="${RICASSO_SIGNING:-$HOME/.config/ricasso-signing}"
[[ -f "$signing/ricasso.p12" ]] && { echo "Already there: $signing"; exit 0; }
umask 077
mkdir -p "$signing"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cat > "$work/request.cnf" <<'CONFIG'
[req]
distinguished_name = name
x509_extensions = extensions
prompt = no
[name]
CN = Ricasso Local Signing
[extensions]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CONFIG
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$work/request.cnf" -keyout "$work/key.pem" -out "$signing/cert.pem" 2> /dev/null
/usr/bin/openssl rand -base64 36 | tr -d '\n' > "$signing/password"
/usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$signing/cert.pem" -name "Ricasso Local Signing" -passout "file:$signing/password" -out "$signing/ricasso.p12"
echo "Made: $signing"
