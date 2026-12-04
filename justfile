set shell := ["bash", "-euo", "pipefail", "-c"]

# Imports between packages use the collection: import "atui:shared/http"
flags := "-collection:atui=src -vet"

default:
    @just --list

# Build both binaries into bin/
build: build-agent build-client

build-agent:
    @mkdir -p bin
    odin build src/agent -out:bin/grokbot-acp {{flags}}

build-client:
    @mkdir -p bin
    odin build src/client -out:bin/agent-tui {{flags}}

run-agent *args:
    @mkdir -p bin
    odin run src/agent -out:bin/grokbot-acp {{flags}} -- {{args}}

run-client *args:
    @mkdir -p bin
    odin run src/client -out:bin/agent-tui {{flags}} -- {{args}}

# Type-check every package, library packages included
check:
    odin check src/agent {{flags}}
    odin check src/client {{flags}}
    odin check src/shared/acp -no-entry-point {{flags}}
    odin check src/shared/http -no-entry-point {{flags}}

test:
    @mkdir -p bin
    odin test tests -out:bin/tests {{flags}}

# Gate D1: Odin's TLS client against a host, certificate checks on. Re-run after an Odin bump.
tls-check host="api2.cursor.sh":
    @mkdir -p bin
    odin run "$(odin root)core/crypto/tls/example" -out:bin/tlsget -- {{host}}
