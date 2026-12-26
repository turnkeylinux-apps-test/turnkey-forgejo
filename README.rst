Forgejo - Beyond coding. We forge.
==================================

`Forgejo`_ is a self-hosted Git service: repositories, issues, pull requests,
wiki, packages. It is free software, developed under the umbrella of the
non-profit association Codeberg e.V. It started from Gitea and has been an
independent project since 2024.

This appliance includes all the standard features in `TurnKey Core`_, and on
top of that:

- Forgejo configurations:

   - Forgejo 15 LTS, supported until July 2027, installed from the binary of the
     project to /usr/local/bin/forgejo. Signature and checksum are verified.

     **Security note**: Forgejo **IS NOT** updated automatically. See below.

   - Set the admin password, email and domain on first boot.
   - Registration is closed: accounts are created by the administrator.
   - MariaDB database, nginx in front of Forgejo, HTTP redirected to HTTPS.
   - Git over HTTPS and SSH, Git LFS.
   - The configuration is in /etc/forgejo/app.ini, repositories and other data in
     /var/lib/forgejo.

- SSL support out of the box.
- Postfix MTA (bound to localhost) to allow sending of email.
- Webmin modules for configuring MySQL and Postfix.

Updates
-------

The administrator is told in the web interface when a new version exists. To
update::

    turnkey-forgejo-update --check
    turnkey-forgejo-update

The command stays in the installed series (15), checks the signature, saves
program, configuration and database in /var/backups/forgejo, and goes back if the
new version does not start. For a newer series read its release notes, then give
the version: ``turnkey-forgejo-update 19.0.1``

Network
-------

The domain must point to the appliance. Use Confconsole to get a certificate from
Let's Encrypt.

Behind another reverse proxy only HTTPS works, which is enough for clone and
push. To use Git over SSH, forward a port to port 22 of the appliance, and write
it in SSH_PORT in /etc/forgejo/app.ini.

Forgejo Actions
---------------

The automations need a `Forgejo Runner`_, not included. Install it on another
machine: it runs the code of the repositories.

From Gitea
----------

Forgejo can only take over the database of Gitea up to version 1.22, see the
`upgrade guide`_. From newer versions copy the single repositories: *New
migration* in the web interface.

Credentials *(passwords set at first boot)*
-------------------------------------------

-  Webmin, SSH, MySQL: username **root**
-  Forgejo: username **forgejo**


.. _Forgejo: https://forgejo.org/
.. _TurnKey Core: https://www.turnkeylinux.org/core
.. _Forgejo Runner: https://forgejo.org/docs/v15.0/admin/actions/
.. _upgrade guide: https://forgejo.org/docs/v15.0/admin/upgrade/
