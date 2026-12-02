#!/usr/bin/bash
set -u

case "${1:-}" in
  login) options=(login --hostname github.com --web) ;;
  switch) options=(switch --hostname github.com) ;;
  *) exit 2 ;;
esac

cd "$HOME" || exit 1
if command -v gh >/dev/null; then
  github_cli=gh
else
  github_cli="$HOME/.local/share/mise/shims/gh"
fi

unset GH_PROMPT_DISABLED
if ! "$github_cli" auth "${options[@]}"; then
  read -r -p 'GitHub account change did not complete. Press Enter to close. ' _
  exit 1
fi
