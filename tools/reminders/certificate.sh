#!/bin/bash
# certificate.sh FOLDER NAME... : a certificate for this Mac, under the names the phone knows it by.
# iOS 6 wants an authority behind it. That one signs a single time, its key is never kept.
set -euo pipefail
folder=$1
shift
umask 077
work=$(mktemp -d "$folder/new.XXXXXX")
trap 'rm -f "$work"/*; rmdir "$work"' EXIT
names=$(printf ',DNS:%s' "$@")
cat > "$work/config" <<CONFIG
[req]
prompt = no
distinguished_name = name
x509_extensions = authority
[name]
CN = Reminders for iOS 6 ($1)
[authority]
basicConstraints = critical,CA:TRUE,pathlen:0
keyUsage = critical,keyCertSign
subjectKeyIdentifier = hash
[server]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
authorityKeyIdentifier = keyid
subjectAltName = ${names#,}
CONFIG
ssl() { /usr/bin/openssl "$@" 2>/dev/null; }
ssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 -config "$work/config" -keyout "$work/once.pem" -out "$work/authority.pem"
ssl req -new -newkey rsa:2048 -nodes -sha256 -subj "/CN=$1" -keyout "$work/key.pem" -out "$work/request"
ssl x509 -req -in "$work/request" -CA "$work/authority.pem" -CAkey "$work/once.pem" -set_serial "0x$(ssl rand -hex 8)" \
    -sha256 -days 3650 -extfile "$work/config" -extensions server -out "$work/certificate.pem"
mv "$work"/{key,certificate,authority}.pem "$folder/"
