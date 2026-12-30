#!/bin/sh
# Everything that must pass before a binary is built or released. Run from the repository root.
set -eu

blood --version
# Fetches the dependencies at the commits and hashes recorded in package.lock.
blood pkg fetch
blood check
blood lint
blood test
