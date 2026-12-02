#!/usr/bin/bash
# identity.sh show            -> prints global git user.name and user.email, one per line
# identity.sh set <login> [email]
#   Sets the global git identity to a GitHub account. Without an email, asks github.com
#   for the token's own account, refuses if it is not <login>, and uses its public email,
#   else its <id>+<login>@users.noreply.github.com address.
set -u

case "${1:-}" in
  show)
    git config --global --get user.name || echo
    git config --global --get user.email || echo
    exit 0
    ;;
  set) ;;
  *) exit 2 ;;
esac

login=${2:-}
email=${3:-}
[[ $login =~ ^[A-Za-z0-9][A-Za-z0-9-]{0,38}$ ]] || exit 2
[[ -z $email || $email =~ ^[^[:space:]\<\>]+@[^[:space:]\<\>]+$ ]] || exit 2

if [[ -z $email ]]; then
  cd "$HOME" || exit 1
  github_cli=$(command -v gh || echo "$HOME/.local/share/mise/shims/gh")
  profile=$(GH_HOST=github.com GH_PROMPT_DISABLED=1 timeout 10 "$github_cli" api --hostname github.com user \
    --jq '"\(.login) \(.id) \(.email // "")"') || exit 1
  read -r account id public_email <<<"$profile"
  [[ ${account,,} == "${login,,}" ]] || exit 3
  [[ $id =~ ^[0-9]+$ ]] || exit 1
  if [[ $public_email =~ ^[^[:space:]\<\>]+@[^[:space:]\<\>]+$ ]]; then
    email=$public_email
  else
    email="$id+$login@users.noreply.github.com"
  fi
fi

git config --global user.name "$login" && git config --global user.email "$email" || exit 1
printf '%s\n%s\n' "$login" "$email"
