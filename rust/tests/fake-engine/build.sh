#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
cc -shared -fPIC -O2 -Wall -Wextra -o libfake_stream_engine.so fake_engine.c
cc -shared -fPIC -O2 -Wall -Wextra -DFAKE_OLD_VERSION -o libfake_stream_engine_old.so fake_engine.c
cc -shared -fPIC -O2 -Wall -Wextra -DFAKE_INCOMPLETE -o libfake_incomplete.so fake_engine.c
