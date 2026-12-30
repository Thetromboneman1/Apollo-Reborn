#!/bin/bash
# Ends every Bazel process of the Swiftgram build.
for _ in $(seq 20); do
  pkill -KILL -f swiftgram-bazel-root || exit 0
  sleep 1
done
echo "::error::Bazel is still running"
exit 1
