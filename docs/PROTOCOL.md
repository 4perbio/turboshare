# HTTP protocol

Base URL: `http://<receiver-lan-ip>:<port>`. The port is 53530 unless it was taken.

## Rules for every request

- The `Host` header must be `<ip-of-this-machine>:<port>`, `127.0.0.1:<port>` or `localhost:<port>`. Anything else gets **403 `bad_host`**.
- Every `/api/*` request needs:
  - the header `X-TurboShare: 1`, otherwise **403 `csrf`**
  - the cookie `ts_sid`, set by pairing, otherwise **401 `not_paired`**
- Control requests (everything except chunk `PUT`s) are rate-limited per session, 500 burst and 50/s. Over the limit you get **429 `rate_limited`**.
- Errors are JSON: `{"error": "<code>", ...}`.
- Every response carries a strict CSP, `nosniff`, `no-store` and `no-referrer`.

## Pages

| Method | Path | Result |
| --- | --- | --- |
| GET | `/` | sender app (`index.html`) |
| GET | `/app.js`, `/styles.css`, `/icon.svg` | assets |
| GET | `/p/<32 hex>` | pairing; see below |

### Pairing: `GET /p/<token>`

- **Valid, unused token:** the token is consumed, `Set-Cookie: ts_sid=<64 hex>; Path=/; HttpOnly; SameSite=Strict` is set, and the response is a `303` redirect to `/`. A new token is generated right away.
- **Request already has a valid session:** `303 → /`.
- **Anything else** (used, expired after 10 min, or unknown): `410` and the "already used" page.

## API

### `GET /api/hello`
```json
{"receiver":"DESKTOP-1","device":"Chrome on Android",
 "limits":{"maxTextBytes":65536,"chunkBytes":8388608,"maxParallel":3,"pingMs":5000}}
```
Clients should use these values. The server enforces its own limits anyway.

### `POST /api/ping` → `{"ok":true}`
Heartbeat. Send it every `pingMs`. A device silent for 15 s is shown as offline.

### `POST /api/away` → `{"ok":true}`
The page is closing: show the device as offline now. The session stays valid.

### `POST /api/bye` → `{"ok":true}`
Ends the session.

### `POST /api/text`
Body: UTF-8 text, at most `maxTextBytes`.

| Response | Meaning |
| --- | --- |
| `200` | accepted |
| `413 too_large` | body is too big; send it as a file instead |
| `400 invalid_utf8` | body isn't valid UTF-8 |
| `400 empty` | nothing but whitespace |

### `POST /api/uploads`
Body: `{"name": "<string ≤1024 chars>", "size": <int 0..2^53>}`, at most 4 KiB.

| Response | Meaning |
| --- | --- |
| `201 {"id","offset":0,"size","done","state"}` | upload created. When `size` is 0 it is already `done`. |
| `400 invalid_json` / `invalid_name` / `invalid_size` | bad request body |
| `429 too_many_uploads` | already 4 active uploads for this session |
| `507 disk_full` | not enough free space (the server keeps a 500 MB margin) |

### `PUT /api/uploads/<id>?offset=<n>`
Body: raw bytes, at most 16 MiB (clients send 8 MiB). `offset` must equal the server's current offset.

| Response | Meaning |
| --- | --- |
| `200 {"offset","done","name"?}` | `name` is the final, possibly renamed, file name |
| `409 offset` / `409 busy` | `{"offset": <server offset>}`; resume from there |
| `413 chunk_too_large` | rejects the chunk |
| `413 beyond_size` | more data than declared; the upload is failed |
| `410 upload_failed` | upload was cancelled or failed; `message` says why |
| `404 unknown_upload` | unknown id, or another session's upload |

### `GET /api/uploads/<id>` → upload status

Returns the same status shape. `state` is one of `active`, `done` or `failed`.

### `DELETE /api/uploads/<id>`
Cancels the upload and deletes the partial data.
