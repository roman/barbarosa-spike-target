#!/usr/bin/env bash
# shellcheck shell=bash
#
# Checking that a secret is the shape its delivery assumes.
#
# Every secret in this project crosses a machine boundary as one line on stdin,
# and several cross together and are read back in the order they were written.
# A value carrying a newline shifts every value after it, so the machine on the
# far side starts with one secret truncated and another holding the tail of the
# first. That failure surfaces minutes later as a 401 or a refused API call,
# with nothing pointing at the cause.
#
# So the shapes that break the protocol are rejected on the sending side, where
# the operator is still watching.

secret_check_line() {
  local name="$1" value="$2"

  [[ $value != *$'\n'* ]] ||
    return 1
  # The one that hides best: it survives `read`, it is invisible in a terminal,
  # and it arrives as a credential that is subtly wrong.
  [[ $value != *$'\r'* ]] ||
    return 2
  [[ $value == "${value#[[:space:]]}" && $value == "${value%[[:space:]]}" ]] ||
    return 3
}

# The same check, phrased for a human. Callers that have a way to die of their
# own use secret_check_line and write their own message.
secret_line_fault() {
  local name="$1" value="$2" rc=0

  secret_check_line "$name" "$value" || rc=$?
  case "$rc" in
    0) return 0 ;;
    1) printf '%s spans multiple lines; it holds command output rather than a secret' "$name" ;;
    2) printf '%s contains a carriage return; it was captured on a machine using CRLF line endings' "$name" ;;
    3) printf '%s has leading or trailing whitespace' "$name" ;;
  esac
  return 1
}
