# Outfit picker

A household wardrobe web app (`warroyo/wardrobe`, private) on
`ubuntu-home`. ChatGPT saves clothes to Google Drive, the app reads Drive, and
`local-qwen` suggests outfits.

| Where | Address |
|---|---|
| Home Wi-Fi and the wired lab network | `http://wardrobe.home.lab:8097/` or `http://10.10.2.116:8097/` |
| Tailnet | `https://ubuntu-home.<tailnet>.ts.net:8444/` |

The app has no login. Anyone on those networks, and every member of the tailnet,
can open it. It is never on Tailscale Funnel and does not listen on the client
VPN's address.

## Deploy

```sh
./provision/outfit-picker-setup.sh
```

It builds the app from a pinned commit, installs `outfit-picker.service`, which
starts at boot, and publishes the tailnet address. If the app ran from a
checkout before, the first run stops that copy and copies its data. The original
data stays in the checkout.

| Path | Holds |
|---|---|
| `~/.local/share/outfit-picker/data/` | the database and pictures |
| `~/.local/share/outfit-picker/before-update/` | the database before each of the last five updates |
| `~/.secrets/outfit-picker/drive-key.json` | the Google service account key, made by hand |
| `~/.secrets/litellm/outfit-picker.key` | the model key, made by `local-ai-setup.sh` |

## Update

Push the app, set `OUTFIT_PICKER_REF` in `provision/lib/outfit-picker.sh` to the
new commit, and run the setup script again.

## Check

```sh
systemctl status outfit-picker --no-pager
docker logs outfit-picker-live-app-1
curl -s http://127.0.0.1:8097/healthz
```

## Go back

To an older build: set the older commit and run the setup script again. If it
cannot read the newer database, stop the service, replace
`data/outfit.db` with the newest file in `before-update/`, delete
`data/outfit.db-wal` and `data/outfit.db-shm` if they exist, and start it.

To the copy in the checkout, as it was on the day of the first deploy:

```sh
sudo systemctl disable --now outfit-picker
cd ~/workspace/outfit-picker && make up
```

## Run a test copy

`make up` in a checkout uses the live port, so it needs another one while the
service runs. Give it its own data too:

```sh
OUTFIT_PORT=8099 OUTFIT_DATA_PATH=./data-test make up
```

## Backups

`outfit-picker-backup.timer` runs at 04:40 and saves the database and the
stored pictures with [restic](https://restic.net), in a container. Backups are
encrypted on this machine before they are written.

| Copy | Where | Covers |
|---|---|---|
| `nas` | `/mnt/nas/backups/outfit-picker` | a dead disk or a deleted row |
| `r2` | a Cloudflare R2 bucket, under `outfit-picker/` | losing the house |

Kept: 14 daily, 8 weekly and 12 monthly versions. A picture that did not change
is stored once. One copy failing does not stop the other; the service then
reports a failure.

The NAS share is open to other machines on the LAN. They cannot read the
backup, but they could delete it, which is one more reason for the R2 copy.

### Set up

1. Run it once for the NAS copy:

   ```sh
   ./provision/outfit-picker-backup-setup.sh
   ```

2. Copy `~/.secrets/outfit-picker/restic-password` into a password manager.
   **Without it no backup can be opened**, and the original is on the machine
   the backups protect against losing.

3. In the Cloudflare dashboard, under R2, create a private bucket, then an
   Account API token with **Object Read & Write** on that bucket only.

4. Create `~/.secrets/outfit-picker/r2.env` in an editor. No quotes and no
   spaces around `=`:

   ```
   R2_ACCOUNT_ID=<account id>
   R2_BUCKET=<bucket name>
   AWS_ACCESS_KEY_ID=<access key id>
   AWS_SECRET_ACCESS_KEY=<secret access key>
   ```

   A bucket in a jurisdiction such as the EU also needs
   `R2_ENDPOINT=https://<account id>.eu.r2.cloudflarestorage.com`.

5. Run the setup script again. It ends with a backup to both.

### Check

```sh
systemctl list-timers outfit-picker-backup.timer
journalctl -u outfit-picker-backup -n 40 --no-pager
~/.local/share/outfit-picker/backup restic nas snapshots
~/.local/share/outfit-picker/backup restic r2 snapshots
```

### Restore

Use `nas`, or `r2` if the NAS is gone. This restores to a scratch folder first:

```sh
mkdir -p ~/outfit-restore
OUT=~/outfit-restore ~/.local/share/outfit-picker/backup restic nas restore latest --target /out
```

Then stop the app and swap the data in. The old data is kept as `data.old`:

```sh
sudo systemctl stop outfit-picker
cd ~/.local/share/outfit-picker
mv data data.old
mkdir data
cp ~/outfit-restore/backup/db/outfit.db data/
cp -r ~/outfit-restore/backup/images data/
sudo systemctl start outfit-picker
```

On a new machine, put `restic-password` (from the password manager) and
`r2.env` back in `~/.secrets/outfit-picker/` before running the setup script.
The script stops when the app has no data, so run `outfit-picker-setup.sh`
first for an empty app, run the setup script, and then restore. Pick the snapshot from before
that empty start: list them with `snapshots` and use its id instead of `latest`.
