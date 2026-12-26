#!/usr/bin/python3
"""Set Forgejo admin password, email and domain

Option:
    --pass=     unless provided, will ask interactively
    --email=    unless provided, will ask interactively
    --domain=   unless provided, will ask interactively
                DEFAULT=www.example.com
"""

import getopt
import json
import os
import re
import secrets
import subprocess
import sys
import time
import urllib.error
import urllib.request

from libinithooks import inithooks_cache
from libinithooks.dialog_wrapper import Dialog
from mysqlconf import MySQL

DEFAULT_DOMAIN = "www.example.com"
CONF = "/etc/forgejo/app.ini"
ADMIN = "forgejo"
URL = "http://127.0.0.1:3000"


def usage(s=None):
    if s:
        print("Error:", s, file=sys.stderr)
    print(f"Syntax: {sys.argv[0]} [options]", file=sys.stderr)
    print(__doc__, file=sys.stderr)
    sys.exit(1)


def wait():
    for _ in range(60):
        try:
            with urllib.request.urlopen(f"{URL}/api/healthz", timeout=5):
                return
        except (urllib.error.URLError, OSError):
            time.sleep(1)
    sys.exit("Error: Forgejo does not answer")


def set_account(password, email):
    """Through the API: on a command line the password would be visible"""
    name = f"turnkey-{secrets.token_hex(8)}"
    token = subprocess.run(
        ["/usr/local/bin/forgejo", "--config", CONF, "admin", "user",
         "generate-access-token", "--username", ADMIN, "--token-name", name,
         "--scopes", "write:admin", "--raw"],
        user="git", group="git", extra_groups=[], cwd="/var/lib/forgejo",
        env={"USER": "git", "HOME": "/home/git", "PATH": "/usr/bin:/bin",
             "FORGEJO_WORK_DIR": "/var/lib/forgejo"},
        text=True, stdout=subprocess.PIPE, check=True).stdout.strip()
    try:
        request = urllib.request.Request(
            f"{URL}/api/v1/admin/users/{ADMIN}", method="PATCH",
            data=json.dumps({"source_id": 0, "login_name": ADMIN,
                             "email": email, "password": password,
                             "must_change_password": False}).encode(),
            headers={"Authorization": f"token {token}",
                     "Content-Type": "application/json"})
        with urllib.request.urlopen(request, timeout=30):
            pass
    except urllib.error.HTTPError as e:
        sys.exit(f"Error: {e.code} {e.read().decode(errors='replace')}")
    finally:
        MySQL().execute("DELETE FROM forgejo.access_token WHERE name=%s;",
                        (name,))


def set_config(domain, email):
    values = {"DOMAIN": domain, "SSH_DOMAIN": domain,
              "ROOT_URL": f"https://{domain}/",
              "NO_REPLY_ADDRESS": f"noreply.{domain}", "FROM": email}
    with open(CONF) as fob:
        content = fob.read()
    for key, value in values.items():
        content, count = re.subn(rf"(?m)^{key} = .*$",
                                 lambda _: f"{key} = {value}", content)
        if count != 1:
            sys.exit(f"Error: {key} not found in {CONF}")
    with open(CONF, "w") as fob:
        fob.write(content)


def main():
    try:
        opts, _ = getopt.gnu_getopt(
            sys.argv[1:], "h", ["help", "pass=", "email=", "domain="])
    except getopt.GetoptError as e:
        usage(e)

    password = os.environ.pop("APP_PASS", "")
    email = domain = ""
    for opt, val in opts:
        if opt in ("-h", "--help"):
            usage()
        elif opt == "--pass":
            password = val
        elif opt == "--email":
            email = val
        elif opt == "--domain":
            domain = val

    dialog = Dialog("TurnKey Linux - First boot configuration")

    if not password:
        password = dialog.get_password(
            "Forgejo password",
            f"Enter new password for the Forgejo '{ADMIN}' account"
            " (administrator).", pass_req=8)

    if not email:
        email = dialog.get_email(
            "Forgejo email",
            f"Enter email address for the Forgejo '{ADMIN}' account.",
            "admin@example.com")
    if re.search(r"\s", email):
        usage("invalid email")
    inithooks_cache.write("APP_EMAIL", email)

    if not domain:
        domain = dialog.get_input(
            "Forgejo domain",
            "Enter the domain to serve Forgejo.", DEFAULT_DOMAIN)
    if domain == "DEFAULT":
        domain = DEFAULT_DOMAIN
    domain = domain.lower()
    if not re.fullmatch(r"[a-z0-9-]+(\.[a-z0-9-]+)*", domain):
        usage("invalid domain")
    inithooks_cache.write("APP_DOMAIN", domain)

    wait()
    set_account(password, email)
    set_config(domain, email)
    subprocess.run(["systemctl", "restart", "forgejo.service"], check=True)
    wait()


if __name__ == "__main__":
    main()
