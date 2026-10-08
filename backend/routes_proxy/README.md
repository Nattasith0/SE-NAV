# SE-NAV V1 Routes Proxy

An isolated server-side proxy for Google Routes API, implemented with Flask on
Python 3.12 and the official `google-maps-routing` client. This step creates
an App Check gate and offline tests. The current Flutter V1 client uses this
proxy for WALK/DRIVE requests through its locally configured HTTPS origin.
This repository does not deploy automatically or assert a particular service's IAM.

## Security boundary

Current source architecture:

`Mobile -> X-Firebase-AppCheck -> Routes Proxy -> verify App Check -> ADC -> Google Routes API`

- No Routes API key in mobile or proxy source.
- No service-account JSON key and no explicit credential-file loading.
- Cloud Run will use a user-managed service account through Application Default
  Credentials (ADC). `GOOGLE_APPLICATION_CREDENTIALS` is **not required by the
  production design**; do not configure a file-based credential on Cloud Run.
- The official Firebase Admin SDK verifies App Check before route processing.
  Its default app initializes lazily once per process with `initialize_app()`
  using ADC; no Firebase config file, App ID or project number is embedded.
- App Check is application attestation, **not user authentication**. No user
  identity or per-user authorization is added here.
- Debug provider is development-only. Production Android will use Play Integrity
  in a later step; it is not configured here. Debug tokens/secrets must never be
  committed or shipped.
- Cloud Run IAM is an independent deployment control. An App Check header does
  not bypass IAM; Flutter currently sends no invocation bearer token. Operators
  must configure and validate the intended mobile invocation boundary without
  removing App Check. No IAM policy is changed by this source snapshot.
- Ordinary App Check verification is used, without limited-use tokens or replay
  protection. Consider replay protection later for especially sensitive endpoints.
- This step makes no cloud changes or live Routes/App Check calls.

## HTTP contract

`GET /health` returns `200 {"status":"ok"}`. It performs no credential discovery,
client initialization or Google request; this is liveness, not upstream readiness.
No App Check header is required on `/health`; the deployment's IAM still applies.

`POST /v1/routes/walk` and `POST /v1/routes/drive` require `X-Firebase-AppCheck` and accept
`Content-Type: application/json`. Missing/blank token returns
`401 {"error":"APP_CHECK_REQUIRED"}`. Invalid, expired or unverifiable token
returns `401 {"error":"APP_CHECK_INVALID"}`. Verification failure never calls
Google Routes. Only verified requests proceed to the existing JSON validation:

```json
{
  "origin": {"latitude": 15.0, "longitude": 100.0},
  "destination": {"latitude": 15.001, "longitude": 100.002}
}
```

The numbers above illustrate the schema only. Tests use synthetic coordinates;
they are not a campus survey or the user's position. Only the two top-level
objects and their latitude/longitude fields are accepted. Coordinates must be
finite numbers in latitude `[-90, 90]`, longitude `[-180, 180]`; booleans, strings,
missing/duplicate fields, nonstandard NaN/Infinity and extra fields (including
`travelMode`) are rejected. The body limit is 16 KiB; oversized bodies also return
`400 INVALID_ARGUMENT`.

The endpoint determines the server-side travel mode: `/v1/routes/walk` uses
`WALK`, and `/v1/routes/drive` uses `DRIVE`. Both accept the identical body and
return the identical three-field response. Do not send `mode` or `travelMode`
in the body. Existing WALK clients need no changes. DRIVE uses the default
traffic-unaware routing; no traffic-aware ETA is promised.

Both modes request no alternatives, traffic preference,
intermediates or route steps. The exact response field mask is:

`routes.distanceMeters,routes.duration,routes.polyline.encodedPolyline`

The first route alone becomes:

```json
{"distanceMeters":150,"duration":"123s","encodedPolyline":"..."}
```

Duration is canonical protobuf duration text, including up to nine fractional
digits when present, compatible with the retained Flutter `CampusRoute` model.
Polyline text is returned without decoding or persistent caching. A missing or
invalid upstream polyline produces an upstream error rather than invalid model data.

| HTTP | Error category |
|---|---|
| 401 | `APP_CHECK_REQUIRED` / `APP_CHECK_INVALID` |
| 400 | `INVALID_ARGUMENT` |
| 404 | `NO_ROUTE` |
| 429 | `RESOURCE_EXHAUSTED` |
| 502 | `ROUTES_UPSTREAM_ERROR` |
| 503 | `ROUTES_UNAVAILABLE` |

Errors have only `{"error":"CATEGORY"}`. Unknown paths/methods use sanitized
`404 NOT_FOUND` / `405 METHOD_NOT_ALLOWED`; unexpected framework errors use
`500 INTERNAL_ERROR`. ADC failure and upstream timeout/unavailability return 503.
The RPC timeout is 15 seconds with automatic retries disabled. A client is created
lazily once per worker and reused; import and health checks are credential-free.

There is no application request/body/exception logging, and Gunicorn access logs
are disabled by default. No coordinates, tokens, ADC details or raw Google errors
are logged or returned by this app. Do not enable SDK debug/body logging. Platform
request logs are a separate future deployment concern: keep coordinates in the
JSON body, never in URL/query strings, and review logging before deployment.

## Offline local validation

From `backend/routes_proxy` on Windows with Python 3.12 installed:

```powershell
py -3.12 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe -m unittest discover -s tests -v
```

Tests inject a mocked client/verifier and use real response protobufs. They require no
credentials or live tokens and make no live API calls. Do not call the walk endpoint with real
credentials merely to test this source step.

For a **local health-only** check without debug mode:

```powershell
.\.venv\Scripts\python.exe -m flask --app app run --host 127.0.0.1 --port 8080 --no-debugger --no-reload
```

Open `http://127.0.0.1:8080/health` only. Flask's development server is for this
loopback check; the container uses Gunicorn (a Unix server, not a Windows server).

## Container

Use **only this directory** as Docker build context, not the Flutter repository:

```text
docker build -t se-nav-routes-proxy .
docker run --rm -p 127.0.0.1:8080:8080 se-nav-routes-proxy
```

The Python 3.12 image copies only `requirements.txt` and `app.py`, runs as a
non-root user and serves without debug on `${PORT}` (default 8080). No credentials
are copied or mounted. The ignore file additionally excludes local secrets,
environments and caches. Runtime direct dependencies are pinned; transitive
dependencies and the Python base image are not a complete reproducible lock.

No Cloud Run deployment commands are provided. For any deployment, validate
App Check, service identity, IAM, quotas/billing and appropriate abuse controls
and user authorization. Follow Google's walking-route warning and attribution
requirements. Production attestation and signing remain separate setup work.

Official references:
- [Verify App Check on a custom backend](https://firebase.google.com/docs/app-check/custom-resource-backend)
- [Routes Python client](https://googleapis.dev/python/routing/latest/)
- [Select response fields](https://developers.google.com/maps/documentation/routes/choose_fields)
- [Cloud Run service identity](https://cloud.google.com/run/docs/securing/service-identity)
