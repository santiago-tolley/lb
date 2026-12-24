# Component Interface Contracts

**Status:** Proposed for the MVP
**Version:** 0.1

This document defines the contracts between the platform components. It
complements the behavior and security requirements in
[Specification.md](./Specification.md). The demo resource limits, timeout
defaults, streaming limits, and retention policy are fixed in that
specification.

## 1. Contract conventions

- Public control-plane routes are versioned under `/api/v1`.
- JSON uses UTF-8, `snake_case` field names, and UTC RFC 3339 timestamps.
- Platform resource IDs and backend IDs are opaque UUIDs.
- `desired_state` is `present` or `absent`; `observed_state` uses the lifecycle
  values `pending`, `ready`, `degraded`, `failed`, `deleting`, and `deleted`.
- Backend health is `unknown`, `healthy`, or `unhealthy`. Instance probe state
  is `ready`, `unready`, or `unreachable`.
- The Manager is authoritative for desired configuration and platform
  lifecycle state. The load balancer is authoritative for its local backend
  probe results. Monitoring reports observations; it does not mutate runtime
  resources or write to the database.
- The Manager generates or echoes an `X-Request-ID` for control-plane
  requests. The ID is returned in responses and included in application logs.
- Internal interfaces are not exposed through the public Ingress.

## 2. Interface overview

| Producer | Consumer | Interface | Purpose |
|---|---|---|---|
| Web interface | Manager | HTTPS REST/JSON | User control-plane operations |
| Manager | PostgreSQL | Private database connection | Durable desired state and observations |
| Manager | Kubernetes API | Namespaced service-account RBAC, Lease election, and TokenReview | Reconcile resources and authenticate Monitoring |
| Manager | Load balancer pods | Versioned configuration artifact via Kubernetes | Deliver desired runtime configuration |
| Monitoring | Kubernetes API | Read-only Kubernetes API access | Discover and identify each running instance |
| Monitoring | Load balancer pods | Internal HTTP probes and status endpoint | Observe process, readiness, and backend health |
| Monitoring | Manager | Authenticated internal REST/JSON | Report instance and backend observations |
| Ingress / Service | Load balancer pods | HTTP data plane | Forward client requests and responses |
| Load balancer | Backend servers | HTTP | Proxy requests and perform active health checks |

## 3. Web interface to Manager

### 3.1 Authentication and authorization

- The React web application calls the same-origin Manager API through the
  external Ingress. It does not access PostgreSQL or Kubernetes directly.
- The web interface uses the embedded login endpoints. `POST
  /api/v1/auth/login` accepts `username` and `password`, returns a generic
  success response and sets an HttpOnly host-only JWT cookie. It also returns
  or establishes a random CSRF token for state-changing browser requests.
- `POST /api/v1/auth/logout` clears the JWT and CSRF cookies. `GET
  /api/v1/auth/me` returns the active local user ID and role.
- API clients may call Manager operations by sending `Authorization: Bearer
  <token>`. Browser requests may use the JWT cookie instead.
- The Manager validates the token, resolves its `issuer` and `subject` to an
  active local user record, and enforces that record's `viewer` or `admin`
  role on every request. It derives resource ownership from the resolved user;
  callers cannot set or override `owner_id`.
- A viewer can list and retrieve only resources they own. An admin can list
  and manage any resource in the single demo tenant.
- Bearer tokens expire after 30 minutes. Embedded demo accounts are provisioned
  by deployment configuration and stored with Argon2id password hashes.
  Passwords are not retrievable or self-service reset in the MVP.
- Cookie-authenticated state changes require `X-CSRF-Token`. Authentication
  cookies are Secure, HttpOnly, host-only, and `SameSite=Strict`. The browser
  must not put bearer tokens or passwords in URLs.
- Failed logins are generic and rate limited. The login endpoint must not
  disclose whether a username exists.
- The API does not treat the request's `Host`, forwarded headers, or
  user-provided resource IDs as proof of identity.

Example login request and successful response:

```json
{
  "username": "admin",
  "password": "configured-at-deployment"
}
```

```json
{
  "user": {
    "id": "2a9d66d5-a8aa-4d3c-a03b-a30d5d1a55ef",
    "role": "admin",
    "is_active": true
  },
  "csrf_token": "random-single-use-session-token",
  "expires_in": 1800
}
```

The password field is never logged or echoed. A successful login sets:

```http
Set-Cookie: lb_session=<jwt>; Max-Age=1800; Path=/; Secure; HttpOnly; SameSite=Strict
Set-Cookie: lb_csrf=<signed-csrf>; Max-Age=1800; Path=/; Secure; SameSite=Strict
```

The `lb_csrf` cookie is intentionally readable by same-origin UI code and
must not be HttpOnly. It contains `<nonce>.<mac>`, where `mac` is
HMAC-SHA-256 using a separate CSRF signing key over the JWT `jti`, a
separator, and the nonce. On every cookie-authenticated state change, the
Manager checks that the header matches the cookie and validates the MAC.
Because the cookie survives a page reload, the UI can read it again without
storing it in web storage. Bearer authentication does not require CSRF.
Login, logout, and `/auth/me` use these standard responses:

| Request | Success | Failure |
|---|---|---|
| `POST /auth/login` | `200`; user and CSRF token | `401` generic credentials error or `429` throttle |
| `POST /auth/logout` | `204`; expired cookies | `403` if a cookie-authenticated request has an invalid CSRF token |
| `GET /auth/me` | `200`; local user and role | `401` if no valid session exists |

Logout clears the browser cookies but does not revoke a copied JWT. A copied
bearer token remains valid until expiry; server-side token revocation is not
part of this demo contract.

### 3.2 Resource representation

The create and replace request body uses the same configuration shape:

```json
{
  "name": "payments",
  "algorithm": "round_robin",
  "listener_port": 8080,
  "replicas": 2,
  "request_timeout_ms": 5000,
  "health_check": {
    "interval_ms": 10000,
    "timeout_ms": 2000,
    "unhealthy_threshold": 3,
    "healthy_threshold": 2
  },
  "backends": [
    {
      "name": "payments-a",
      "url": "http://payments-a.example.test:8080",
      "health_check_url": "http://payments-a.example.test:8080/healthz"
    },
    {
      "name": "payments-b",
      "url": "http://payments-b.example.test:8080"
    }
  ]
}
```

`health_check_url` is optional and defaults to the backend URL. The Manager
assigns backend IDs. The `health_check` thresholds and timing values are
configuration fields. The Manager materializes documented defaults for
omitted optional values before persisting a revision. Backend names are
required and unique within each revision.

The Manager returns a resource representation with this shape:

```json
{
  "id": "0a9b9e88-0830-4e51-98a9-bb283ae1803d",
  "name": "payments",
  "generation": 3,
  "desired_state": "present",
  "observed_state": "pending",
  "endpoint": null,
  "ingress": {
    "host": null,
    "ready": false
  },
  "instances": {
    "desired": 2,
    "ready": 0
  },
  "conditions": [],
  "created_at": "2026-01-15T12:00:00Z",
  "updated_at": "2026-01-15T12:01:00Z"
}
```

List responses wrap resources in an `items` array and include an opaque
`next_cursor` (or `null` when there are no more results). A successful
`GET /api/v1/load-balancers/{id}` also returns the current generation in an
`ETag` header, formatted as a quoted integer such as `"3"`, for conditional
updates.

Each condition contains a stable `type`, machine-readable `reason`, safe
human-readable `message`, boolean `status`, and `last_transition_time`.
Responses do not expose credentials, raw backend probe errors, or another
user's resources.

Create and replace responses include a configuration snapshot in the detail
representation:

```json
{
  "id": "0a9b9e88-0830-4e51-98a9-bb283ae1803d",
  "generation": 3,
  "configuration": {
    "name": "payments",
    "algorithm": "round_robin",
    "listener_port": 8080,
    "replicas": 2,
    "request_timeout_ms": 5000,
    "health_check": {
      "interval_ms": 10000,
      "timeout_ms": 2000,
      "unhealthy_threshold": 3,
      "healthy_threshold": 2
    },
    "backends": [
      {
        "id": "4df4c4a0-4512-4c5c-90bd-937fd30e48ed",
        "name": "payments-a",
        "url": "http://payments-a.example.test:8080",
        "health_check_url": "http://payments-a.example.test:8080/healthz"
      }
    ]
  },
  "desired_state": "present",
  "observed_state": "pending"
}
```

List response:

```json
{
  "items": [],
  "next_cursor": null,
  "limit": 20
}
```

The default list limit is 20 and the maximum is 100. `next_cursor` is opaque
and must not be interpreted as a database offset or resource ID.

### 3.3 Operations and outcomes

Manager API JSON request bodies are limited to 1 MiB. The Manager rejects a
larger declared body with `413` before decoding; it also enforces the limit
while reading chunked bodies.

| Request | Required role | Success response |
|---|---|---|
| `POST /api/v1/load-balancers` | `admin` | `202 Accepted`; body contains the resource, `Location` points to its detail URL |
| `GET /api/v1/load-balancers` | `viewer` or `admin` | `200 OK`; paginated resources visible to the caller |
| `GET /api/v1/load-balancers/{id}` | `viewer` or `admin` | `200 OK`; resource visible to the caller |
| `PUT /api/v1/load-balancers/{id}` | `admin` | `202 Accepted`; body contains the new desired generation |
| `DELETE /api/v1/load-balancers/{id}` | `admin` | `202 Accepted`; deletion is asynchronous |

Create requests include an `Idempotency-Key`. Repeating a create with the
same key and same request returns the original resource; reusing the key with
a different request returns `409 Conflict`. Names are unique
case-insensitively among active resources in the demo tenant. Each accepted
update increments the resource generation.
Update requests include `If-Match` with the current ETag; a stale generation
returns `412 Precondition Failed`. A repeated delete is treated as successful
if deletion is already in progress or complete.

List requests use `limit` and an opaque `cursor`; the Manager applies
authorization before pagination. A detail request for an inaccessible
resource returns `404 Not Found`, avoiding disclosure of its existence.

### 3.4 Errors

All API errors use one envelope:

```json
{
  "error": {
    "code": "validation_failed",
    "message": "The configuration is invalid.",
    "details": [
      {
        "field": "backends[0].url",
        "code": "unsupported_scheme",
        "message": "Backend URLs must use HTTP."
      }
    ]
  },
  "request_id": "req-7c968ec5"
}
```

Use HTTP status codes consistently: `400` malformed input, `401`
unauthenticated, `403` forbidden action or invalid CSRF token, `404` missing
or inaccessible resource, `409` name/idempotency conflict, `412` stale
generation, `413` request body too large, `422` semantically invalid
configuration or platform quota, `429` rate limit exceeded, `502` invalid or
oversized upstream response, `504` upstream deadline exceeded, and `5xx`
unexpected server failures. Messages must not include secrets, stack traces,
or sensitive backend details. If a streamed response exceeds its limit after
bytes have been sent, the server closes the connection; it cannot replace the
partial response with a 502.

## 4. Manager to PostgreSQL

- The schema, constraints, and lifecycle tables are defined in
  [DatabaseSchema.md](./DatabaseSchema.md).
- PostgreSQL is private to the Manager. The web interface, Monitoring, and
  load balancer processes never connect to it directly.
- The Manager owns schema migrations and is the only writer of platform
  resource records. Health observations reach persistence through the
  Monitoring-to-Manager API.
- A resource record stores its stable ID, owner ID, desired configuration,
  desired generation, observed generation/state, endpoint/Ingress status,
  timestamps, and safe latest conditions.
- A Manager transaction commits a desired configuration change and its
  generation before reconciliation begins. Reconciliation can resume after a
  restart by comparing persisted desired state with Kubernetes state.
- Health reports are deduplicated by report ID. Reports for an older
  generation may be retained as history but must not overwrite the current
  generation's observed state.
- Database credentials are supplied through deployment secrets, not
  configuration files committed to source control.

The repository/data-access layer is an internal Manager boundary, not a
network API exposed to other components.

## 5. Manager to Kubernetes

- The Manager uses the Kubernetes API with a service account restricted by
  RBAC to the platform namespace and resource kinds it manages. Manager
  replicas use Kubernetes Lease-based leader election; only the active leader
  performs reconciliation. API request handling and transactional desired-state
  writes remain available on every replica.
- The active leader increments the Lease `leaseTransitions` fencing epoch on
  takeover. Every reconcile work item reloads the current desired generation
  from PostgreSQL before acting. Managed Kubernetes objects carry both
  `lb.santiago.dev/desired-generation` and
  `lb.santiago.dev/controller-epoch` annotations.
- Every update uses a Kubernetes `resourceVersion` precondition. The leader
  rereads the object and refuses to write if the object's desired generation
  or controller epoch is newer than the work item. On an update conflict, it
  rereads the database and Kubernetes object and repeats the stale-work
  checks; it never retries a stale manifest unchanged. Updates use a
  GET/Update cycle with the fetched `resourceVersion`, not an unconditional
  patch that can overwrite a newer generation. Creates that conflict with an
  existing object also reread and apply these checks.
- Observed-state writes are conditional on the resource still having the
  generation being reconciled, for example
  `UPDATE ... WHERE desired_generation = $generation`. A stale reconcile may
  not advance `observed_generation`, clear a newer condition, or report an
  older generation as ready.
- Manager leader election uses a Lease named `lb-manager-leader` in the
  platform namespace. RBAC permits get/create/update/patch of that Lease.
  Database locks still serialize API mutations; they are not used as the
  reconciliation leader lock.
- Election defaults are a 15-second Lease duration, 10-second renewal deadline,
  and 2-second retry period. A leader that loses the Lease cancels its
  reconciliation context and stops issuing Kubernetes writes.
- Only the elected Manager leader applies Kubernetes mutations. All
  replicas may serve API requests and commit desired state. A follower that
  receives a request relies on the shared database; the leader's reconciler
  discovers committed changes by watch or bounded polling.
- For each platform load balancer, reconciliation manages a Deployment, an
  internal ClusterIP Service, versioned configuration artifacts, and an
  Ingress. Resource names are deterministic from the platform load-balancer ID;
  labels include that ID and the desired generation.
- Reconciliation is declarative and idempotent: retrying the same desired
  generation must converge to the same resources, not create duplicates.
- The Manager observes Deployment rollout/readiness, pod readiness, and
  Ingress status through the Kubernetes API. Kubernetes readiness is not
  inferred from the load balancer's public endpoint.
- In demo mode, the Ingress host is derived from the configured Ingress
  address as `<load-balancer-id>.<ingress-ip>.nip.io` only when the operator
  explicitly selects nip.io. The Manager must not depend on
  `status.loadBalancer.ingress` being populated. The operator configures
  `LB_PUBLIC_ADDRESS` and `LB_PUBLIC_BASE_DOMAIN`; the Manager computes the
  host and endpoint from these settings. For local Kind, use a local wildcard
  DNS mapping such as `*.lb.localhost` to loopback or explicitly configured
  nip.io with address `127.0.0.1`. A single `localhost` host is not sufficient
  to distinguish multiple load balancers.
- Kubernetes Ingress exposes HTTP on port 80 (HTTPS is not terminated by the
  MVP unless the operator supplies TLS). The configured `listener_port` is
  the load-balancer container and Service target port, not the public Ingress
  port. The Ingress backend points to that Service target port.
- The Manager alone owns creation and deletion of these resources. Monitoring
  can list/watch only the pod metadata needed for discovery and cannot mutate
  workloads.
- Kubernetes API failures are recorded as a safe condition and retried with
  bounded backoff. They do not silently turn a failed operation into success.

## 6. Manager to load balancer configuration

The MVP uses Kubernetes-delivered configuration rather than a public or
pod-to-Manager administration API:

- The Manager writes an immutable, versioned configuration artifact for each
  desired generation and references it from the Deployment's pod template.
- The artifact contains a schema version, load-balancer ID, generation,
  listener settings, timeout and health-check settings, algorithm, and
  backend IDs/URLs. It contains no credentials; backend URLs containing
  embedded user-info are rejected.
- A pod validates the complete artifact before becoming ready. An invalid
  artifact makes the pod unready and reports a safe configuration error in
  logs/status.
- An update rolls out pods using the new generation. A pod serves traffic only
  with one fully loaded generation; it never partially applies a configuration.
  The Manager reports a generation observed only after the new pods become
  ready.
- Configuration artifacts are readable only by the platform workload service
  accounts. Old artifacts are retained only as long as needed for rollout and
  rollback, then removed according to the retention policy.

The Kubernetes ConfigMap contains a JSON or YAML artifact with this logical
shape:

```json
{
  "schema_version": 1,
  "load_balancer_id": "0a9b9e88-0830-4e51-98a9-bb283ae1803d",
  "generation": 3,
  "name": "payments",
  "algorithm": "round_robin",
  "listener_port": 8080,
  "replicas": 2,
  "request_timeout_ms": 5000,
  "health_check": {
    "interval_ms": 10000,
    "timeout_ms": 2000,
    "unhealthy_threshold": 3,
    "healthy_threshold": 2
  },
  "backends": [
    {
      "id": "4df4c4a0-4512-4c5c-90bd-937fd30e48ed",
      "name": "payments-a",
      "url": "http://payments-a.example.test:8080",
      "health_check_url": "http://payments-a.example.test:8080/healthz"
    }
  ]
}
```

The artifact name is `lb-<load-balancer-id>-config-<generation>`. The pod
template mounts only the artifact for its generation. Kubernetes rejects a
pod template update that does not reference a complete, schema-versioned
artifact.

## 7. Monitoring to Kubernetes and load balancers

### 7.1 Instance discovery

Monitoring uses read-only Kubernetes API access to list/watch pods carrying
the platform load-balancer labels. It obtains pod IP, pod UID, load-balancer
ID, and configuration generation. It probes each pod IP directly so each
instance can be attributed independently; it does not use the public Ingress
or the Manager's status response as a substitute for a direct probe.

### 7.2 Load balancer probe endpoints

Monitoring calls these endpoints over the cluster network:

- `GET /healthz`: `200` means the process is alive. It does not depend on
  backend availability.
- `GET /readyz`: `200` means the pod has valid configuration and can serve
  requests; `503` means it is not ready.
- `GET /internal/v1/backend-health`: returns the pod's current backend
  observations. Health and status endpoints listen on a dedicated internal
  port that is not published by the data-plane Service or Ingress; network
  access is restricted to Monitoring. The endpoint returns backend IDs,
  health state, probe timestamps, and bounded error codes—not backend URLs,
  response bodies, credentials, or raw error text.

Example backend-health response:

```json
{
  "load_balancer_id": "0a9b9e88-0830-4e51-98a9-bb283ae1803d",
  "instance_id": "pod-uid",
  "config_generation": 3,
  "observed_at": "2026-01-15T12:02:00Z",
  "backends": [
    {
      "backend_id": "4df4c4a0-4512-4c5c-90bd-937fd30e48ed",
      "state": "healthy",
      "last_probe_at": "2026-01-15T12:01:58Z",
      "last_error_code": null
    }
  ]
}
```

Monitoring owns the instance-probe interval and failure threshold. Backend
probe intervals and thresholds are part of the load balancer configuration.
Missing or malformed responses count as probe failures; Monitoring applies
the configured threshold before reporting a health transition.
Only the Monitoring leader probes and reports. The second replica is a
standby elected using the `lb-monitoring-leader` Lease, preventing duplicate
probe traffic and health reports. When a pod cannot be reached, Monitoring
still sends an `unreachable` report for its pod UID and observed generation.

## 8. Monitoring to Manager health reports

Monitoring sends reports to
`POST /api/v1/internal/health-reports` over the cluster network. This route is
not exposed through the public Ingress. Each report is authenticated as a
service identity with permission to submit health observations only.

Monitoring authenticates with its projected Kubernetes ServiceAccount token
in `Authorization: Bearer <token>`. The Manager validates the token using the
Kubernetes TokenReview API and requires the subject
`system:serviceaccount:lb-demo:lb-monitoring`. Internal transport runs within
the cluster network and a NetworkPolicy restricts this route to Monitoring,
the Manager, and Kubernetes control-plane traffic. The projected token does
not leave the cluster.

Monitoring's projected ServiceAccount token uses the audience
`lb-manager-internal` and a 10-minute lifetime. The Manager submits a
TokenReview with that audience and requires the exact configured subject.
The Manager's ServiceAccount requires the cluster-scoped
`authentication.k8s.io` `tokenreviews` `create` permission to call TokenReview;
it does not need permission to list or read TokenReview objects. This
additional cluster-scoped permission is limited to token validation and must
be documented in the deployment RBAC.

```json
{
  "report_id": "b19e855d-51b9-493b-a2f4-62217eab1246",
  "load_balancer_id": "0a9b9e88-0830-4e51-98a9-bb283ae1803d",
  "instance_id": "pod-uid",
  "config_generation": 3,
  "observed_at": "2026-01-15T12:02:00Z",
  "instance_state": "ready",
  "backends": [
    {
      "backend_id": "4df4c4a0-4512-4c5c-90bd-937fd30e48ed",
      "state": "healthy",
      "last_probe_at": "2026-01-15T12:01:58Z",
      "last_error_code": null
    }
  ]
}
```

The Manager validates the service identity, resource ID, backend IDs, and
generation. It deduplicates `report_id` and records a hash of the canonical
payload. A duplicate with the same payload returns `200 OK` without applying
the observation twice; reuse of the ID with different content returns
`409 Conflict`. It updates the resource's observed state only when the report
applies to the current generation and instance and the resource's desired
state is still `present`. Reports arriving during deletion do not restore
ready status. A first accepted report returns `202 Accepted`. Unknown
resources or invalid reports return a safe `4xx` error.

Monitoring reports observations only. The Manager remains responsible for
persisting state and requesting remediation through Kubernetes reconciliation.

## 9. Ingress, load balancer, and backend data plane

- The Ingress routes only the configured hostname and listener port to the
  load balancer's ClusterIP Service target port. Public Ingress traffic uses
  port 80; the configured listener port is internal to the Service. The
  Service distributes requests among ready pods.
- The load balancer accepts requests only for its configured host. The
  Ingress overwrites or removes client-supplied forwarded headers; the load
  balancer trusts those headers only from the configured Ingress.
- The load balancer accepts HTTP requests and proxies method, path, query,
  body, and applicable end-to-end headers. It removes hop-by-hop headers,
  sets the backend `Host` appropriately, and treats forwarded client headers
  as trustworthy only when they were set by a configured trusted Ingress.
- For each client request, the load balancer selects a healthy backend using
  per-instance round robin. It streams request/response data subject to the
  size and timeout limits defined by the main specification.
- The load balancer returns the backend response, or a documented gateway
  error if there is no healthy backend or a request fails: 503 when no backend
  is healthy, 502 for connection/protocol failures, and 504 for request
  deadline expiration. It does not expose internal failure details to the
  client. Oversized-body behavior is defined in Specification.md, including
  the fact that a streamed response can only be terminated after bytes have
  already reached the client.
- Active backend probes are HTTP `GET` requests to the configured health-check
  URL. A `2xx` response is success; non-`2xx` and timeouts are failure.
- Backend URLs and resolved destinations are validated against the platform's
  network policy. Health-check endpoints do not create an exception to that
  policy. The load balancer resolves and validates addresses for each new
  connection, pins the selected address for the dial, and blocks redirects.
