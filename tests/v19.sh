#!/bin/bash
# acceptance test of the Forgejo appliance, on a booted machine
set -euo pipefail

result=${TKL_TEST_RESULT:?}
password=${TKL_TEST_APP_PASS:?}
conf=/etc/forgejo/app.ini
work=$(mktemp -d /tmp/forgejo-v19.XXXXXX)
repo=tkl-test-$$
fail() { echo "forgejo: $*" >&2; exit 1; }
domain=$(sed -n 's/^DOMAIN = //p' $conf)
base=https://$domain
printf 'machine %s login forgejo password %s\n' "$domain" "$password" >"$work/netrc"
chmod 600 "$work/netrc"
web() { curl -ksS -m 30 --resolve "$domain:443:127.0.0.1" --resolve "$domain:80:127.0.0.1" "$@"; }
code() { web -o /dev/null -w '%{http_code}' "$@"; }
api() { web -f --netrc-file "$work/netrc" -H 'Content-Type: application/json' "$@"; }
get() { python3 -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]])' "$1"; }
key=
cleanup() {
    [ -z "$key" ] || api -X DELETE "$base/api/v1/user/keys/$key" || true
    api -X DELETE "$base/api/v1/repos/forgejo/$repo" 2>/dev/null || true
    rm -rf "$work"
}
trap cleanup EXIT

for unit in forgejo.service mariadb.service nginx.service; do
    systemctl --quiet is-active $unit || fail "$unit not running"
    systemctl --quiet is-enabled $unit || fail "$unit not enabled"
done
grep -q '\[40forgejo\] successfully completed' /var/log/inithooks.log || fail "first boot"

# web, administrator, closed registration
version=$(api "$base/api/v1/version" | get version)
[[ $version == 15.0.* ]] || fail "unexpected version $version"
[ "$(web -o /dev/null -w '%{http_code} %{redirect_url}' "http://$domain/a?b=c")" = "301 $base/a?b=c" ] || fail "HTTP is not redirected"
[ "$(code "$base/")" = 200 ] || fail "home page"
[ "$(api "$base/api/v1/user" | get is_admin)" = True ] || fail "administrator"
[ "$(code -u forgejo:turnkey "$base/api/v1/user")" = 401 ] || fail "wrong password accepted"
! web "$base/user/sign_up" | grep -q 'name="retype"' || fail "registration is open"
[ "$(mysql -N -B forgejo -e 'SELECT COUNT(*) FROM user')" = 1 ] || fail "unexpected accounts"
[ "$(mysql -N -B forgejo -e "SELECT COUNT(*) FROM access_token WHERE name LIKE 'turnkey-%'")" = 0 ] || fail "token of the first boot left"

# rights and secrets
[ "$(stat -c '%U %G %a' $conf)" = 'root git 640' ] || fail "rights of $conf"
for f in /usr/local/bin/forgejo $conf /var/lib/forgejo/custom/templates/custom/footer.tmpl; do
    ! runuser -u git -- test -w $f || fail "$f can be changed by the service"
done
! grep -qE '@SECRET@|^(PASSWD|[A-Z_]*(SECRET|TOKEN|SECRET_KEY)) = *$' $conf || fail "secrets not set"
for name in INTERNAL_TOKEN JWT_SECRET LFS_JWT_SECRET SECRET_KEY PASSWD; do
    value=$(sed -n "s/^$name = //p" $conf)
    [ ${#value} -ge 32 ] || fail "$name too short"
    ! grep -qF -- "$value" /var/log/inithooks.log || fail "$name in the log"
done
! grep -qF -- "$password" /var/log/inithooks.log || fail "password in the log"
! ss -Hltn | awk '{print $4}' | grep -E ':(3000|3306)$' | grep -vE '^(127\.0\.0\.1|\[::1\]):' || fail "internal port open"

# Git over HTTPS, with a large file in LFS
export GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 HOME=$work
cp "$work/netrc" "$work/.netrc"
grep -qE "[[:space:]]$domain( |\$)" /etc/hosts || { echo "127.0.0.1 $domain # tkl-test" >>/etc/hosts
    trap 'cleanup; sed -i "/ # tkl-test\$/d" /etc/hosts' EXIT; }
git config --global http.sslVerify false
git config --global user.name test; git config --global user.email test@example.com
git config --global init.defaultBranch main; git lfs install --skip-repo >/dev/null
api --data "{\"name\":\"$repo\",\"private\":true}" "$base/api/v1/user/repos" >/dev/null
git init -q "$work/a"; cd "$work/a"
git lfs track '*.bin' >/dev/null
head -c 3000000 /dev/urandom >big.bin
printf 'Title\n=====\n\n*word*\n\n.. include:: %s\n\n.. raw:: html\n\n   <b id="tklraw">x</b>\n' $conf >README.rst
git add -A; git commit -qm one
git push -q "$base/forgejo/$repo.git" main 2>"$work/err" || { cat "$work/err"; fail "push over HTTPS"; }
git clone -q "$base/forgejo/$repo.git" "$work/b" 2>"$work/err" || { cat "$work/err"; fail "clone over HTTPS"; }
cmp big.bin "$work/b/big.bin" || fail "LFS"
[ "$(code "$base/forgejo/$repo")" = 404 ] || fail "private repository visible"
# a page of the repository must not show files of the server
sha=$(git rev-parse HEAD)
api -X PATCH --data '{"private":false}' "$base/api/v1/repos/forgejo/$repo" >/dev/null
web -f "$base/forgejo/$repo/src/commit/$sha/README.rst" >"$work/page.html" || fail "page of the file"
api --data "$(python3 -c 'import json; print(json.dumps({"Text": open("README.rst").read(), "Mode": "file", "FilePath": "README.rst"}))')" \
    "$base/api/v1/markup" >"$work/markup.html" || fail "markup"
grep -q '<em>word</em>' "$work/markup.html" || fail "reStructuredText not shown"
for f in "$work/page.html" "$work/markup.html"; do
    ! grep -qF -- "$(sed -n 's/^SECRET_KEY = //p' $conf)" "$f" || fail "a file of the server is shown"
    ! grep -q 'tklraw"' "$f" || fail "raw HTML accepted"
done

# Git over SSH
ssh-keygen -q -t ed25519 -N '' -f "$work/id"
key=$(api --data "{\"title\":\"tkl-test\",\"key\":\"$(cat "$work/id.pub")\"}" "$base/api/v1/user/keys" | get id)
export GIT_SSH_COMMAND="ssh -i $work/id -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
echo two >two; git add two; git commit -qm two
git push -q "git@127.0.0.1:forgejo/$repo.git" main 2>"$work/err" || { cat "$work/err"; fail "push over SSH"; }
! $GIT_SSH_COMMAND git@127.0.0.1 id 2>/dev/null | grep -q uid= || fail "shell through SSH"

# check for new versions
api -X POST "$base/api/v1/admin/cron/update_checker" >/dev/null || fail "check for new versions"

# restart
cd /
systemctl restart mariadb.service forgejo.service nginx.service
for _ in {1..60}; do [ "$(code "$base/api/healthz")" != 200 ] || break; sleep 1; done
[ "$(api "$base/api/v1/repos/forgejo/$repo/commits?limit=5" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')" = 2 ] || fail "repository after the restart"

# updates: only the refusals, nothing is installed
! turnkey-forgejo-update 1.0.0 >"$work/up" 2>&1 || fail "older version accepted"
grep -q 'older version' "$work/up" || fail "update command"

cat >"$result" <<EOF
package_source=binary of the Forgejo project, signature and checksum verified at build
installed_version=$version
runtime_checks=services, first boot, administrator, closed registration, rights, secrets, Git over HTTPS and SSH, LFS, private repository, reStructuredText without inclusion, restart
updater_command=turnkey-forgejo-update
EOF
