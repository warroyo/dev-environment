# The lab's AI from other machines on the LAN

LiteLLM ([local-ai.md](local-ai.md)) listens on `127.0.0.1:4000` on
`ubuntu-home`. Apps on other lab machines reach it through one door on the
wired lab network:

```
app on the LAN ──its own key──▶ ubuntu-home: Caddy 10.10.2.116:4001
                                    │ only the API paths
                                    ▼
                                LiteLLM 127.0.0.1:4000 ──tailnet──▶ EVO-X2
```

| Where the app runs | Base URL |
|---|---|
| on `ubuntu-home` | `http://127.0.0.1:4000/v1` |
| any other machine on `10.10.2.0/24` | `http://10.10.2.116:4001/v1` |

If the UniFi gateway has a DNS record for it, such as `ai.home.arpa`, use the
name instead of the address. Caddy answers to any name.

## What the door does

`provision/lib/litellm-lan.sh`, run by `litellm-lan.service`.

- **Listens on the wired lab address only**, never `0.0.0.0`: this machine
  also carries the client VPN.
- **Answers `10.10.2.0/24` only** (`LITELLM_LAN_NETWORKS`). Others get a 403.
- **Passes exact paths** (`LITELLM_LAN_PATHS`): `/v1/models`,
  `/v1/chat/completions`, `/v1/responses`, `/v1/embeddings` and `/mcp`.
  Anything else is a 404, so the admin UI, the key API and `/metrics`, which
  has no login, stay on loopback. Do not widen it to `/v1/*`: LiteLLM has
  management routes under `/v1`.
- **Checks no keys.** LiteLLM does, one key per client.

It is a separate stack from LiteLLM because Caddy exits while the LAN address
does not exist, as can happen at boot. The unit then retries every 20 seconds,
and LiteLLM's own clients do not notice.

## Add an app

1. Put its name in `LITELLM_CLIENTS` (`provision/lib/litellm.sh`).
2. Run `./provision/local-ai-setup.sh`. The key is written to
   `~/.secrets/litellm/<name>.key`, with no MCP servers unless
   `LITELLM_MCP_GRANTS` lists some ([mcp-gateway.md](mcp-gateway.md)).
3. Give the app the base URL, the key and a model: `local-qwen`, or
   `local-qwen-fast` if it cannot turn thinking off itself and gives up early.

Do not hand out a key made in the admin UI without setting its MCP scope: a
key without one can use every MCP server.

## Limits

- **Plain HTTP.** Anyone who can sniff the lab LAN can read keys and prompts.
- **The address must not change.** It comes from DHCP, so reserve it in UniFi.
  After a change, re-run the setup and update the apps or the DNS record.
- **One request at a time.** Flash-Next queues the rest, so a long job from one
  app makes the others wait.

## Verify

`provision/verify-server.sh` checks the address, that the API paths ask for a
key and that the admin paths are not published. From another lab machine:

```sh
curl -s -o /dev/null -w '%{http_code}\n' http://10.10.2.116:4001/v1/models   # 401
curl -s -o /dev/null -w '%{http_code}\n' http://10.10.2.116:4001/ui/         # 404
```

## Turn it off

```sh
sudo systemctl disable --now litellm-lan.service
```

The next setup run turns it back on, unless `install_litellm_lan` is taken out
of `local-ai-setup.sh` and `server-bootstrap.sh`.
