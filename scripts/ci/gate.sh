#!/bin/sh
# Everything that must pass before a binary is built or released. Run from the repository root.
set -eu

blood --version
# Fetches the dependencies at the commits and hashes recorded in package.lock.
blood pkg fetch
# --frozen: Blood resolves dependencies as locked and fetched, without downloading any. It does not sandbox the network.
blood check --frozen
blood lint --frozen
blood test --frozen
