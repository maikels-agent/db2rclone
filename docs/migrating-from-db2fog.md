# Migrating from db2fog

This guide covers switching a Rails app from
[db2fog](https://github.com/openfoodfoundation/db2fog) to db2rclone. It has
a generic part, then step-by-step instructions for the Open Food Network
(OFN).

## What changes

| | db2fog | db2rclone |
|---|---|---|
| Storage library | fog gems (`fog-aws`, `fog-rackspace`, …) | the `rclone` binary (no runtime gems) |
| Config | `DB2Fog.config = {…}` in an initializer | `config/db2rclone.yml` (ERB + YAML, one section per Rails env) |
| Rake tasks | `db2fog:backup`, `db2fog:clean`, `db2fog:restore` | `db2rclone:backup`, `db2rclone:prune`, `db2rclone:list`, `db2rclone:restore[key]` |
| File name | `dump-<database>-YYYYMMDDHHMM.sql.gz` | `<app>-<env>-YYYYMMDDTHHMMSS.sql.gz` |
| Restore newest | `rake db2fog:restore` (via `most-recent-dump-<database>.txt`) | `rake db2rclone:restore[latest]` |
| Retention | everything from the last 24 h, one per day for 7 days, one per week **forever** | the `keep_last` newest, newest per day for `keep_daily` days, newest per ISO week for `keep_weekly` weeks (defaults 0, 7 and 4) |
| Max dump size | 5 GB (single PUT) | no practical limit (multipart upload) |
| Credentials | on the command line (`-p'…'`), visible in `ps` | defaults file / `PGPASSWORD` / env vars, never in `ps` |

### Retention: decide before you switch

db2rclone's defaults keep much less than db2fog did:

- *Keep everything from the last 24 h.* db2rclone counts backups, not
  hours: set `keep_last` to your number of backups per day (6 with
  backups every 4 hours).
- *Keep a weekly backup forever.* The default `keep_weekly: 4` keeps about
  one month of history. To keep it close to "forever", set a large value,
  e.g. `keep_weekly: 520` (≈ 10 years).

To keep the old behaviour with 4-hourly backups:

```yaml
retention:
  keep_last: 6
  keep_daily: 7
  keep_weekly: 520
```

### Existing db2fog backups

db2rclone's `list` and `prune` only look at files named after the
configured `name:`. Your old `dump-…` files are therefore **never listed
and never pruned**. They stay in the bucket until you delete them. The
easiest way to remove them is a lifecycle rule on the `dump-` and
`most-recent-dump-` prefixes, set to expire them once you are happy with
the new backups (e.g. 90 days after the switch).

You can still restore an old file by passing its full name:

```
bin/rake "db2rclone:restore[dump-mydb-202611300400.sql.gz]" CONFIRM=yes
```

db2fog's PostgreSQL dumps lack `--if-exists` and contain `OWNER`/`GRANT`
statements, so they can't be restored all-or-nothing into an empty
database. db2rclone recognises the `dump-…-YYYYMMDDHHMM.sql.gz` name and
restores those files the way db2fog did: not in a transaction, carrying
on past errors (e.g. a `DROP` of a table that doesn't exist yet). Check
the output for errors, and restore a staging copy first if you can.

### Generic steps

1. Install rclone on every host that runs backups or restores. Prefer the
   official package from <https://rclone.org/downloads/> (or pin a
   version). Distro packages can be very old (Ubuntu 20.04 ships 1.50).
   db2rclone needs ≥ 1.47; the `no_check_bucket` option recommended below
   needs ≥ 1.52. db2rclone never reads an `rclone.conf`; the remote is
   defined only by `config/db2rclone.yml`.
2. In the `Gemfile`, replace `db2fog` and the fog storage gems with
   `gem "db2rclone"`. Check that nothing else uses fog before you remove it.
3. Delete `config/initializers/db2fog.rb` and create
   `config/db2rclone.yml` (option mapping below).
4. Point your scheduler at `db2rclone:backup` and `db2rclone:prune`.
5. Check the setup on staging:
   ```
   bin/rake db2rclone:backup
   bin/rake db2rclone:list
   bin/rake db2rclone:prune DRY_RUN=1
   bin/rake "db2rclone:restore[latest]" CONFIRM=yes   # staging only!
   ```

### Option mapping

Every key under `rclone:` becomes `RCLONE_CONFIG_BACKUP_<KEY>`. rclone
**silently ignores unknown keys**, so a typo shows up only as a
confusing auth or endpoint error.

| fog option | rclone key |
|---|---|
| `provider: 'AWS'` | `type: s3`, `provider: AWS` |
| `aws_access_key_id` | `access_key_id` |
| `aws_secret_access_key` | `secret_access_key` |
| `region` | `region` (set it explicitly; empty means `us-east-1`) |
| `host` + `scheme` (S3-compatible) | `provider: Other` (or the specific provider), `endpoint: <scheme>://<host>` |
| `path_style: true` | `force_path_style: true` (default for `provider: Other`) |
| `directory` | top-level `bucket:` |
| `provider: 'Rackspace'` | `type: swift`, `env_auth: false`, `auth: https://identity.api.rackspacecloud.com/v2.0` |
| `rackspace_username` | `user` |
| `rackspace_api_key` | `key` |
| `rackspace_region` (`:ord`) | `region` (upper case: `ORD`) |
| `rackspace_auth_url` | `auth` |
| `database_options: { pg_version: … }` | not needed |

Quote ERB-inlined secrets with `.to_json` so characters like `#`, `:`
or a leading `*` cannot break the YAML: `secret_access_key: <%=
ENV["X"].to_json %>`.

### MySQL / MariaDB: character set

Like db2fog, db2rclone dumps in the Rails `encoding` (`utf8mb4` if none
is set). If you previously added `--default-character-set` to
`dump_options` as a workaround, you can remove it.

---

## Open Food Network

Current setup (openfoodnetwork `master`, ofn-install `master`):

- `Gemfile`: `db2fog` (OFN fork, `rails-7` branch), `fog-aws ~> 2.0`,
  `mime-types`.
- `config/initializers/db2fog.rb`: S3-compatible provider when
  `S3_BACKUPS_HOST` is set (`S3_BACKUPS_ACCESS_KEY`/`_SECRET`/`_SCHEME`);
  otherwise AWS with the **image-storage keys** from
  `Spree::Config[:s3_access_key]`/`[:s3_secret]` and
  `S3_BACKUPS_REGION || S3_REGION`.
- `config/sidekiq_scheduler.yml`: `db2fog:backup` every 4 h,
  `db2fog:clean` daily at 02:45, both enabled only when
  `S3_BACKUPS_BUCKET` is set.
- ofn-install `playbooks/restore_backup.yml`: runs `rake db2fog:restore`
  (no argument = most recent dump).

### 1. openfoodnetwork changes

`Gemfile`:

```diff
-gem "db2fog", github: "openfoodfoundation/db2fog", branch: "rails-7"
-gem "fog-aws", "~> 2.0" # db2fog does not support v3
-gem "mime-types" # required by fog
+gem "db2rclone"
+gem "mime-types" # used by ReportBlob
```

Keep `mime-types`: `app/models/report_blob.rb` uses `MIME::Types`.

Delete `config/initializers/db2fog.rb` and add `config/db2rclone.yml`.
It reads the same environment variables, so no server secrets need to
change:

```yaml
<%
  host   = ENV["S3_BACKUPS_HOST"].presence
  scheme = ENV["S3_BACKUPS_SCHEME"].presence || "https"
  region = ENV["S3_BACKUPS_REGION"].presence || ENV["S3_REGION"].presence

  if host
    access_key = ENV["S3_BACKUPS_ACCESS_KEY"]
    secret     = ENV["S3_BACKUPS_SECRET"]
  else
    # Same as db2fog: AWS backups reuse the image-storage keys.
    access_key = Spree::Config[:s3_access_key]
    secret     = Spree::Config[:s3_secret]
  end
%>
default: &default
  bucket: <%= ENV["S3_BACKUPS_BUCKET"].to_s.to_json %>
  retention:
    keep_last: 6       # backups run every 4 hours: the last 24 h
    keep_daily: 7
    keep_weekly: 520   # db2fog kept one per week forever
  rclone:
    type: s3
    provider: <%= host ? "Other" : "AWS" %>
<% if host %>
    endpoint: <%= "#{scheme}://#{host}".to_json %>
<% end %>
<% if region %>
    region: <%= region.to_json %>
<% end %>
    access_key_id: <%= access_key.to_s.to_json %>
    secret_access_key: <%= secret.to_s.to_json %>
    # Don't try to create/check the bucket: needs fewer permissions.
    no_check_bucket: true

production:
  <<: *default

staging:
  <<: *default
```

`config/sidekiq_scheduler.yml`:

```diff
 backup:
   class: "RakeJob"
-  args: ["db2fog:backup"]
+  args: ["db2rclone:backup"]
   cron: "0 */4 * * *" # every 4 hours
   enabled: <%= ENV.fetch("S3_BACKUPS_BUCKET", false).present? && true %>
 backup_clean:
   class: "RakeJob"
-  args: ["db2fog:clean"]
+  args: ["db2rclone:prune"]
   cron: "45 2 * * *" # every day at 2:45am
   enabled: <%= ENV.fetch("S3_BACKUPS_BUCKET", false).present? && true %>
```

Backups will be named `openfoodnetwork-production-….sql.gz` (or
`openfoodnetwork-staging-…`), next to the old `dump-open_food_network_prod-…`
files in the bucket root. **If two instances share a bucket** (e.g.
several staging servers), give each one its own `prefix:` or `name:`,
otherwise they list and prune each other's backups. (db2fog had the same
problem, because every instance used the database name
`open_food_network_prod`.)

### 2. ofn-install changes

- Install rclone on app servers. Add it to the `common` role, preferably
  from the official .deb at a pinned version rather than the Ubuntu
  package (see Generic steps).
- `playbooks/restore_backup.yml`: restore the newest backup by default,
  or a specific one:
  ```yaml
  - name: restore backup # no-changed-when
    command: "{{ bundle_path }} exec rake db2rclone:restore[{{ backup_key | default('latest') }}] CONFIRM=yes"
    args:
      chdir: "{{ current_path }}"
  ```
  Pass `-e backup_key=…` with a key from `rake db2rclone:list`, or with
  an old `dump-open_food_network_prod-….sql.gz` key.
- `pg_dump`/`psql` are already on the servers. Make sure the host you
  restore *onto* has a `psql` at least as new as the `pg_dump` that made
  the dump: since the August 2025 security releases (e.g. 16.10, 17.6),
  dumps begin with a `\restrict` command that older `psql` versions
  reject.

### 3. Storage permissions

With `no_check_bucket: true` the backup keys need only `s3:ListBucket`
on the bucket and `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` on
its objects. Two recommendations:

- **Use dedicated backup keys on AWS too.** Today, AWS instances back
  up with the image-storage keys, so a leak of either set exposes both
  buckets. Set `S3_BACKUPS_ACCESS_KEY`/`_SECRET` and change the ERB above
  to prefer them.
- **Turn on bucket versioning** (with a noncurrent-version expiry, e.g.
  30 days) or Object Lock. Anything that can run `prune` can also delete
  every backup. Versioning makes deletes, whether from a bug, a bad
  retention setting or a compromised server, recoverable.

### 4. Roll-out

1. Deploy to one staging server, run the verification steps above and
   check the Sidekiq log after the next scheduled run.
2. Deploy everywhere.
3. Add a lifecycle rule that expires `dump-` and `most-recent-dump-`
   objects after, say, 90 days.
