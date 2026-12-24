# Load Balancer Platform Specification

**Status:** Draft  
**Version:** 0.1

## 1. Purpose

The platform lets users create and manage software load balancers. Each load
balancer is an application deployed as one or more managed container instances;
it is not a cloud-provider or hardware load balancer. The application receives
client requests, selects a configured backend, forwards the request, and
returns the backend response to the original client.

The platform consists of a Manager API, a web interface, a managed runtime for
load balancers, a Monitoring component, and persistent storage.

## 2. Scope and assumptions

### MVP scope

- HTTP reverse proxying between clients and configured HTTP backends.
- Round-robin backend selection.
- Active backend health checks; requests are routed only to healthy backends.
- Create, retrieve, update, and delete load balancer configurations.
- Deploy each load balancer as a managed workload with an addressable service
  and an externally reachable ingress route.
- Direct health checks of the running load balancer, independent of the
  Manager's read/status API.
- Persist desired configuration and report deployment/runtime status.

### Assumptions to validate

- HTTP is the initial supported protocol. HTTPS termination, raw TCP/UDP
  forwarding, and TLS certificate management are not part of the MVP.
- The platform has access to a container orchestration environment and an
  isolated project or namespace in which it may create and manage workloads.
- A backend is identified by a URL with an `http` scheme.
- The runtime must provide an ingress controller or equivalent to make each
  load balancer's endpoint externally reachable. For the demo, hostnames use
  nip.io and encode the Ingress IP; this is a DNS convenience, not a production
  DNS solution. Local-only deployments may use `localhost` hostnames or a
  local hosts-file/DNS entry instead.

## 3. Users and primary workflows

### Create a load balancer

1. A user submits a name and configuration through the web interface or
   Manager API.
2. The Manager validates the request and persists the desired configuration.
3. The Manager creates or updates the managed workload, internal service, and
   ingress route.
4. The load balancer and its ingress route become ready, and the Manager
   reports the externally reachable endpoint and observed status.

### Update a load balancer

1. A user submits a configuration change.
2. The Manager validates and persists the new desired configuration.
3. The Manager applies the change to the workload. A running instance must
   receive a consistent configuration; requests already in progress should
   finish where practical.
4. The Manager reports whether the new configuration was applied or failed.

### Delete a load balancer

1. A user requests deletion.
2. The Manager marks the resource as deleting and removes its ingress route,
   service, and managed workload.
3. The Manager records completion and retains or removes configuration and
   history according to the platform's data-retention policy.

### Detect an unhealthy load balancer

1. Monitoring probes the load balancer's health endpoint directly, not through
   the Manager's status endpoint.
2. Monitoring records the result and informs the Manager when the load balancer
   is unhealthy or unreachable.
3. The Manager marks the observed state and asks the runtime to restart or
   replace unhealthy instances through its normal reconciliation behavior.
   Repeated failures must be visible to the user.

## 4. System components

### 4.1 Web interface

- Create, view, update, and delete load balancers.
- Show desired configuration, endpoint, deployment state, and recent health
  status.
- Display validation and deployment errors in actionable form.
- Use the Manager API; it must not access the database or orchestration
  platform directly.
- Implement with React and TypeScript using Vite.
- Use React Router for navigation and TanStack Query for server-state caching,
  loading, retries, and invalidation after lifecycle mutations.
- Use a component library and Tailwind CSS only where they reduce repetitive
  demo UI implementation; the choice must not replace server-side authorization
  or validation.
- Serve static production assets behind the Ingress and route `/api/v1/*`
  requests to the Manager over the cluster network.

### 4.2 Manager

- Expose the authenticated control-plane API.
- Validate and persist desired configuration.
- Create, update, and delete runtime resources and ingress routes for each load
  balancer.
- Track desired state separately from observed state.
- Accept health reports from Monitoring and expose status to authorized users.
- Report the externally reachable endpoint and ingress readiness.
- Reconcile persisted desired state with the runtime after Manager restarts.
- Make create and update operations safe to retry; repeated requests must not
  create duplicate resources.

### 4.3 Load balancer application

- Run as a managed container instance, isolated from the Manager control plane.
- Accept HTTP requests on its configured listener.
- Actively probe configured backends and select only healthy backends using
  round-robin selection for the MVP.
- Expose each backend's health state and last probe result for monitoring.
- Forward the request while preserving the original request semantics and
  relevant headers.
- Return the backend's status, headers, and body to the original client.
- Return a clear gateway error when no backend is available or a backend
  request fails.
- Expose health endpoints and structured operational logs.
- Apply configuration updates atomically so a request is handled with one
  coherent configuration version.

For multiple replicas, round-robin state is local to each instance in the MVP;
global ordering across instances is not guaranteed.

### 4.4 Monitoring

- Probe each load balancer directly at its health endpoint, independently of
  the Manager API.
- Collect each instance's per-backend health state and last probe result.
- Record probe time, result, and failure reason.
- Report health transitions and sustained failures to the Manager.
- Use configurable probe interval and failure threshold for instance probes.
- Avoid terminating instances directly. The Manager and runtime controller own
  remediation, avoiding conflicting lifecycle control.

### 4.5 Persistence

- Store load balancer identity, desired configuration, desired and observed
  states, runtime resource references, timestamps, and health history.
- Use the proposed PostgreSQL schema in [DatabaseSchema.md](./DatabaseSchema.md)
  as the source of truth for table structure, relationships, and migrations.
- Enforce case-insensitive uniqueness of load balancer names among active
  resources in the single demo tenant; a name becomes reusable when deletion
  is requested.
- Preserve desired state across Manager restarts.
- Use schema migrations and backups appropriate to the selected database.

## 5. Functional requirements

### 5.1 Load balancer configuration

Each load balancer configuration must include:

- Stable platform-generated ID.
- User-provided name.
- One or more uniquely named backends. Backend IDs are assigned by the
  Manager and remain stable when the same logical backend is retained across
  adjacent configuration generations.
- One or more backend URLs, with an optional health-check URL per backend
  (defaults to that backend's URL).
- Load-balancing algorithm; `round_robin` is the only MVP value.
- Listener port and replica count, subject to platform limits.
- Optional request timeout with a documented default and maximum.

The demo uses the following fixed configuration limits:

| Setting | Default | Allowed range |
|---|---:|---:|
| Name length | none | 1-128 characters |
| Backends per load balancer | none | 1-10 |
| Replicas | 1 | 1-3 |
| Listener port | 8080 | 1024-65535 |
| Request timeout | 5000 ms | 100-30000 ms |
| Backend probe interval | 10000 ms | 1000-60000 ms |
| Backend probe timeout | 2000 ms | 100-10000 ms |
| Healthy threshold | 2 | 1-10 consecutive successes |
| Unhealthy threshold | 3 | 1-10 consecutive failures |
| Maximum request body | 10 MiB | fixed for the MVP |
| Maximum response body | 10 MiB | fixed for the MVP |

The Manager materializes omitted defaults before persisting a revision. Requests
with a declared `Content-Length` larger than 10 MiB must be rejected as `413
Request Entity Too Large` before contacting a backend. For chunked or
otherwise unknown-length requests, the runtime counts bytes while streaming;
if the limit is crossed it terminates the upstream request and returns 413
when the client response has not started. If a response has already started,
it closes both connections and the client must treat the result as failed.
The backend may have received a partial request, so the runtime must not retry
it automatically.

For a response with a declared `Content-Length` larger than 10 MiB, the
runtime returns `502 Bad Gateway` before forwarding response headers. For
chunked or otherwise unknown-length responses, it streams up to the limit and
then closes the upstream and client connections. Since headers or body bytes
may already have been sent, it cannot replace the response with a gateway
error; clients must treat an incomplete response as failed. The runtime must
not buffer an unbounded body or report a truncated transfer as successful.
This is a data-plane body limit. Manager API JSON bodies have a separate
1 MiB limit and return 413 before request decoding.

Configuration validation must reject duplicate names in scope, invalid URLs,
unsupported schemes, invalid ports, empty backend lists, and unsupported
algorithms. Updates must validate the complete resulting configuration before
applying any changes.

### 5.2 Backend health checks

- Each load balancer instance periodically sends an HTTP `GET` to each
  configured backend's health-check URL.
- A `2xx` response counts as a successful probe. A non-`2xx` response or
  timeout counts as a failure.
- Use configurable probe interval, timeout, and consecutive success/failure
  thresholds to avoid reacting to transient failures. Their defaults must be
  documented.
- A backend is eligible for routing only after it meets the success threshold.
  Backends that are unknown or unhealthy are excluded from round robin; a
  recovered backend rejoins after meeting the success threshold.
- If no backend is healthy, return the documented gateway error and expose the
  condition in load balancer status.
- Return `503 Service Unavailable` when no backend is healthy, `502 Bad
  Gateway` for a connection or protocol failure, `504 Gateway Timeout` when
  the request deadline expires, and `413 Request Entity Too Large` for an
  oversized client request.

The backend probe timeout must be less than or equal to the probe interval.
The runtime probes one backend at a time, and probe requests do not count
toward the backend routing request timeout.

### 5.3 Data-plane behavior

- Forward HTTP method, path, query, body, and applicable headers to the chosen
  backend.
- Do not forward hop-by-hop headers as end-to-end headers.
- Return backend responses to the client without changing their status or body,
  except for documented proxy-generated headers.
- Use the configured timeout and return a gateway timeout if the backend does
  not respond in time.
- If no backend is healthy or a selected backend fails, return the status
  defined in Section 5.2 and log the failure without exposing internal details
  to the client.
- Support streamed request/response bodies within the MVP's documented size
  and timeout limits; buffering behavior and limits must be explicit.

Request and response bodies are streamed, but each direction is limited to
10 MiB. The Manager and load balancer do not support WebSocket upgrades or
unbounded chunked-body buffering.

The request timeout is a wall-clock deadline from the beginning of upstream
request processing through completion of the response body. It includes body
streaming and response transfer. The ingress controller must permit the same
30-second maximum and must not buffer request or response bodies beyond the
runtime's configured limits.

### 5.4 Lifecycle and status

The Manager API must support create, get/list, update, and delete operations.
Operations must return a stable resource ID and a clear outcome. Asynchronous
runtime provisioning operations must expose a pending state and a way to
observe completion.

Minimum lifecycle states:

- `pending`: accepted but not yet ready.
- `ready`: desired configuration is deployed, at least one instance is ready,
  and its ingress route is ready.
- `degraded`: one or more replicas or backends are unhealthy. The service may
  still be available; if no backend is healthy, requests receive a gateway
  error.
- `failed`: deployment or operation failed and service is not ready.
- `deleting`: deletion is in progress.
- `deleted`: terminal state after runtime resources have been removed; the
  resource is retained only as a tombstone until the retention policy purges
  it.

The system must distinguish desired state from observed state and include the
last error and update time when relevant.

## 6. Interface requirements

Detailed request/response contracts and internal component boundaries are
defined in [Interfaces.md](./Interfaces.md).

### 6.1 Manager API

The API is versioned and uses HTTPS in deployment. It accepts short-lived
JWT bearer tokens. The MVP uses an embedded demo login implemented by the
Manager; it has no separate identity-provider service or public registration
flow.

The embedded login implementation must provide:

- `POST /api/v1/auth/login` — authenticate a configured demo account.
- `POST /api/v1/auth/logout` — clear the browser session cookies.
- `GET /api/v1/auth/me` — return the stable user ID, role, and active status.

Login requests contain `username` and `password`. The Manager maps the username
to a stable local subject and role, verifies the password against an Argon2id
hash, and issues a 30-minute JWT after successful authentication. Demo
accounts are provisioned at startup or migration time from deployment
configuration; plaintext passwords are never stored. The MVP provides no
self-service registration or password reset.

The browser receives the JWT in a host-only, `Secure`, `HttpOnly`,
`SameSite=Strict` cookie. The cookie is not shared across nip.io hostnames and
must not use the `.nip.io` parent domain. API clients may instead send the
JWT as `Authorization: Bearer <token>`. JWT validation must verify the issuer,
audience, signature, expiration, and required identity claims.

Every state-changing request using a cookie must require a separate random
CSRF token sent in `X-CSRF-Token`. The login endpoint establishes the CSRF
token and the logout endpoint clears it. Read-only requests do not require
the CSRF token. Failed login attempts return a generic `401 Unauthorized`
result and must not reveal whether a username exists. The demo should limit
failed login attempts to five attempts per username per minute and return
`429 Too Many Requests` when the limit is exceeded.

The login cookie has a maximum age of 30 minutes and is not refreshed
automatically. Logout clears the browser cookies and ends that browser's
session. It does not revoke a copied JWT: bearer tokens remain valid until
their 30-minute expiry. The UI must not claim that logout revokes tokens held
by other clients.

At minimum it provides:

- `POST /api/v1/load-balancers` — create.
- `GET /api/v1/load-balancers` — list.
- `GET /api/v1/load-balancers/{id}` — retrieve configuration and status.
- `PUT /api/v1/load-balancers/{id}` — replace configuration.
- `DELETE /api/v1/load-balancers/{id}` — delete.

Responses must use consistent error objects containing a machine-readable code,
a safe human-readable message, and field-level validation details where
applicable. Authentication and authorization are required for all
control-plane operations, including list and health-status reads. Resource
responses must include the externally reachable endpoint when assigned and the
ingress route's observed readiness.

An authenticated principal is associated with a stable user ID and has one of
two demo roles:

- `viewer`: list and retrieve load balancers.
- `admin`: create, update, delete, and retrieve load balancers.

The platform operates as one logical demo tenant. Every load balancer has an
`owner_id` set from the authenticated user's stable ID. An admin may manage
any resource in the demo tenant. A viewer may only view resources. Ownership
must be enforced server-side in authorization checks and every database query;
UI visibility is not an authorization boundary.

### 6.2 Health endpoints

Each load balancer exposes:

- `GET /healthz`: process is alive.
- `GET /readyz`: instance has loaded valid configuration and can accept traffic.

Monitoring must probe the running load balancer directly. These endpoints
should not reveal configuration, credentials, or backend details.

## 7. Security and reliability requirements

- Authenticate Manager API and web-interface users with short-lived JWT bearer
  tokens issued by the embedded demo login.
- Validate JWT issuer, audience, signature, expiry, and required identity
  claims. Reject missing or expired credentials consistently.
- Store only Argon2id password hashes for embedded demo accounts. Never store
  plaintext passwords, JWTs, or password-reset secrets.
- Provision embedded demo accounts through Kubernetes Secrets or deployment
  configuration. The demo must not contain a hardcoded default password.
- Issue JWTs with a 30-minute lifetime and a stable `iss`, configured `aud`,
  stable subject claim, local user ID, unique `jti`, and role. The role used for
  authorization must be resolved from the local database, not trusted solely
  from the token role claim.
- Protect cookie-authenticated state changes with a signed double-submit CSRF
  token. The JWT cookie is HttpOnly; the separate CSRF cookie is Secure,
  SameSite=Strict, host-only, and readable by the UI so it can send
  `X-CSRF-Token`. Format the cookie as `<nonce>.<mac>`, where `mac` is
  HMAC-SHA-256 using a separate CSRF signing key over the JWT `jti`, a
  separator, and the nonce. Compare the header with the cookie, verify the
  MAC, and reject invalid or cross-site requests. Do not set authentication
  cookies on a shared parent domain.
- Require `admin` authorization for create, update, and delete operations.
  Require `viewer` or `admin` authorization for read operations, and enforce
  resource ownership for tenant records.
- Use HTTPS for browser and API traffic, and configure CORS to allow only the
  demo web-interface origin.
- Treat a demo tenant as a security boundary: derive ownership from the
  authenticated principal and never accept it as a client-controlled field.
- Store the stable user ID, role, and load balancer `owner_id` in application
  records. Do not expose other users' resources through list or detail APIs.
- Use Kubernetes Secrets or an equivalent secure mechanism for database
  credentials, JWT signing or verification material, and service credentials.
- Store credentials and signing keys in a secret-management mechanism, never
  in plain-text logs or API error messages.
- Do not store bearer tokens in URL query parameters or logs. Keep the UI free
  of broad local-storage secret handling where secure HTTP-only session cookies
  can be used.
- Run load balancer containers with least privilege, non-root where supported,
  and only the network permissions they need.
- Restrict orchestration permissions granted to the Manager to the resources
  and namespace it manages.
- Expose only load balancer data-plane routes through ingress; never expose
  Manager control-plane operations through those routes.
- Validate backend URLs and prevent configuration from targeting prohibited
  destinations according to an explicit network policy.
- Treat nip.io only as a hostname-to-IP DNS convenience, never as an
  authentication, authorization, or tenant-isolation mechanism. Do not put
  secrets or sensitive internal names in nip.io hostnames; DNS queries may be
  visible to external DNS operators and resolvers, and the service does not
  proxy or protect traffic.
- Do not set authentication cookies for the shared `.nip.io` parent domain.
  Use host-only cookies and validate allowed request hosts against the
  configured load-balancer hostname.
- Apply backend URL and egress policy checks to the resolved destination as
  well as the URL hostname. nip.io can resolve names to private or otherwise
  sensitive IP addresses, so it must not be used to bypass SSRF protections.
- Allow only HTTP backend destinations whose resolved address is either
  globally routable or explicitly allowlisted by the operator. Reject
  loopback, private, link-local, multicast, unspecified, reserved, IPv4-mapped
  IPv6, cluster service/pod, and cloud metadata addresses unless the exact
  destination is explicitly allowlisted for the demo. Resolve and validate
  all A/AAAA answers at connection time, pin the validated address for that
  connection, and repeat validation on every new connection. Do not follow
  backend or health-check redirects. Network egress policy must enforce the
  same destination allowlist; standard Kubernetes NetworkPolicy alone cannot
  express arbitrary DNS-name rules.
- Use a domain controlled by the platform operator and explicitly managed DNS
  for production; nip.io availability and resolution are an external
  dependency unsuitable as a production guarantee.
- Apply resource limits and quotas to prevent unbounded container, CPU, and
  memory use.
- Handle Manager restarts without losing desired state or duplicating
  runtime resources.
- Gracefully stop instances and allow in-flight requests a bounded drain period
  during updates and deletion.
- Emit structured logs and metrics without logging request bodies or secrets
  by default.

## 8. Observability

The platform must provide:

- Per-load-balancer desired/observed state and last health check.
- Per-backend health state and last probe result.
- Metrics for request count, response status, latency, backend selection,
  backend failures, and instance readiness.
- Logs correlated by load balancer ID and request/trace ID where available.
- Alerts or status transitions for sustained health-check failures and
  deployment failures.

## 9. Non-functional requirements

This demo has no production availability guarantee. The implementation must
nonetheless:

- Avoid a single failed load balancer instance taking down other load balancers.
- Support horizontal scaling of the Manager and Monitoring components without
  duplicate conflicting work.
- Use bounded timeouts, retries, and resource consumption.
- Document supported scale limits, request-size limits, and expected
  availability.
- Provide database backup and restore procedures.

### 9.1 Demo resource limits

The following limits apply to the demo deployment and are intentionally
bounded; they are not production capacity guarantees. Twenty load balancers
with three replicas each require 60 load-balancer pods, 6 CPU and 7.5 GiB of
memory requests, and up to 12 CPU and 15 GiB of memory limits, before platform
workloads and Kubernetes node overhead.

| Component | Resource/request limit | Operational limit |
|---|---|---|
| Total load balancers | 20 active resources | 10 backends and 3 replicas per resource |
| Load-balancer pod | 100m CPU request, 200m CPU limit; 128Mi memory request, 256Mi memory limit | 1-3 replicas |
| Manager | 100m CPU request, 500m limit; 128Mi memory request, 256Mi limit | 1-2 replicas |
| Monitoring | 100m CPU request, 500m limit; 128Mi memory request, 256Mi limit | 1-2 replicas |
| PostgreSQL | 250m CPU, 256Mi memory request; 1 CPU, 512Mi limit | One demo instance |
| Manager API JSON request | 1 MiB maximum body | 30-second maximum request timeout |
| API list | 20 resources per page | Maximum 100 resources per page |
| Idempotency key | 24-hour replay window | Maximum 24 hours |

The Manager rejects creation or scaling that would exceed the 20-resource or
60-replica platform ceiling with `422 Unprocessable Entity`, including a
machine-readable limit detail. A Kubernetes ResourceQuota independently caps
aggregate workload requests and limits, including 6 CPU/7.5 GiB requested and
12 CPU/15 GiB limited for load-balancer pods at the platform maximum. The
local smoke profile uses a smaller quota of five active resources with one
replica each. If available cluster capacity is insufficient, the resource
remains pending/degraded with an actionable condition; it must not be reported
ready.

### 9.2 Demo timeouts and operational limits

| Operation | Limit |
|---|---:|
| Manager-to-Kubernetes API request | 10 seconds |
| Kubernetes reconciliation retry | 5 seconds initial, 60 seconds maximum |
| Kubernetes API retry attempts | 5 attempts |
| Backend request default timeout | 5000 ms |
| Backend request maximum timeout | 30000 ms |
| Backend probe interval | 10000 ms default |
| Backend probe timeout | 2000 ms default |
| Monitoring instance probe interval | 10000 ms |
| Monitoring instance failure threshold | 3 consecutive failures |
| Instance graceful shutdown/drain | 10 seconds |
| Tombstone purge window | 24 hours after deletion completes |
| Health-history retention | 24 hours or 10000 rows per load balancer, whichever comes first |
| Configuration revision retention | 20 revisions per load balancer |
| Idempotency-record retention | 24 hours |
| PostgreSQL backup | Manual or one local backup per demo session |

Database backups and restoration are required for the demo environment but do
not require a production RPO/RTO. Backups must exclude bearer tokens and
signing keys.

## 10. MVP acceptance criteria

1. An authorized user can create a load balancer with at least two valid HTTP
   backends and see its deployment progress and externally reachable endpoint.
2. A client outside the platform's runtime network can send requests to the
   endpoint and have them distributed among healthy backends by
   round robin within each instance, and each response is returned to the
   original client.
3. A backend failing its health check is excluded from routing and rejoins
   round robin after it passes the configured recovery threshold.
4. Updating the backend list changes routing without leaving an instance with
   partially applied configuration.
5. Invalid configuration is rejected with a useful validation response and
   does not alter the currently running configuration.
6. Deleting a load balancer removes its ingress route, service, and workload
   and reports completion.
7. Monitoring can detect an unhealthy instance by probing the load balancer
   directly, report the failure to the Manager, and show the resulting state.
8. A Manager restart does not lose desired configuration; reconciliation
   restores missing runtime resources.
9. Backend timeout or total backend failure produces a documented gateway
   response, a recorded failure, and no secret leakage.
10. An unauthenticated caller cannot access Manager operations. `viewer` users
    can read resources, `admin` users can manage resources, and the server
    prevents access to another user's records.

## 11. Test plan

Testing is required to verify behavior, not merely to execute the implementation.
The test suite must include unit tests, integration tests, and end-to-end
functional tests. Tests must be deterministic and independent of external
internet services, certificates, production DNS, and real cloud resources.
Where nip.io or Kubernetes Ingress behavior is part of a test, use a local
mock or a controlled test cluster; the demo DNS service must not be assumed
to be available for test success.

### 11.1 Unit tests

Unit tests must cover normal behavior and boundary/edge cases. The implementation
must add or update unit tests for every change to validation, routing,
authentication, authorization, lifecycle, health reporting, or configuration
application.

Minimum unit-test coverage includes:

- Configuration validation:
  - Empty and overlong names.
  - Case-insensitive duplicate backend and load-balancer names.
  - Empty, duplicate, or missing backend identifiers and names.
  - Invalid URLs, unsupported schemes, credentials in URLs, missing ports,
    and out-of-range ports.
  - Empty backend lists and unsupported algorithms.
  - Invalid replica counts, listener ports, request limits, probe intervals,
    thresholds, and timeout values.
- Round-robin routing:
  - One backend, multiple backends, backend list wrapping, and an empty
    eligible set.
  - Excluding unknown and unhealthy backends and rejoining recovered backends.
  - Stable routing state across individual replicas and a separate state per
    load-balancer instance.
- Health thresholds:
  - Success below threshold, success at threshold, failure below threshold,
    failure at threshold, and recovery after a failure streak.
- Proxy behavior:
  - Method, path, query, body, and applicable-header forwarding.
  - Hop-by-hop header removal and timeout/total-failure responses.
  - Streaming boundaries and configured size limits.
  - Atomic configuration replacement without mixing revisions.
- Authentication and authorization:
  - Missing, malformed, wrong-issuer, wrong-audience, invalid-signature,
    expired, and inactive-user tokens.
  - Embedded login success and failure, password-hash mismatch, unknown
    username, inactive account, login throttling, cookie logout, and CSRF
    rejection.
  - Viewer and admin permissions, owner and non-owner reads, and denied
    create, update, and delete operations.
- Lifecycle and API behavior:
  - Create idempotency, conflicting idempotency keys, stale generations,
    repeated deletes, and not-found versus forbidden disclosure behavior.
  - Pagination before and after authorization.
  - Desired, observed, and deleted-state transitions, including invalid
    transitions.
- Persistence and reconciliation decisions:
  - Generation ordering and rejection of observations from an older or unknown
    generation.
  - Report deduplication and payload/hash mismatch behavior.

Unit tests must include a branch and boundary assertion, not only the happy
path, for each validation rule and state transition. Tests must not depend on
a live database, Kubernetes cluster, network listener, clock, or DNS resolver;
use deterministic clocks and mocks/fakes at external boundaries.

### 11.2 Integration tests

Integration tests must verify contracts between real or representative
components and use Gherkin `Given` / `When` / `Then` scenarios for
behavior-oriented coverage. Gherkin feature files belong in the integration
test suite, and they must be traceable to the functional requirements and MVP
acceptance criteria. Gherkin is the scenario format; implementation may use a
test runner and fixtures appropriate to the language stack.

Minimum integration coverage includes:

- Manager REST API + PostgreSQL:
  - Create, retrieve, list, update, and delete resources.
  - Idempotent create and update generation checks.
  - Ownership and role enforcement on every operation.
  - Schema migration upgrade and fresh-database initialization.
  - Transactions, constraints, tombstone retention, and restart recovery.
- Manager + Kubernetes:
  - Deployment, internal Service, ConfigMap/configuration artifact, and
    Ingress reconciliation.
  - Deterministic resource naming and no duplicate resources on repeated
    reconciliation.
  - Update and deletion cleanup.
  - Pod/Ingress readiness reflected in observed lifecycle state.
- Runtime + backend HTTP servers:
  - Healthy and unhealthy backend routing.
  - Threshold transitions, backend recovery, timeout, and no-healthy-backend
    responses.
  - Request and response forwarding, streaming, and gateway errors.
- Monitoring + load-balancer endpoints:
  - Direct `GET /healthz` and `GET /readyz` probes.
  - Per-instance and per-backend report delivery to the Manager.
  - Sustained failures and report deduplication.
- Web interface + Manager API:
  - Authentication, create/update/delete actions, status display, and
    authorization visibility.
  - Validation and server error messages shown without leaking secrets.

Integration tests must use ephemeral PostgreSQL and Kubernetes-compatible test
environments or representative local substitutes. External DNS, nip.io, and
public certificate services must be absent from the required test path.

### 11.3 Functional tests

Functional tests must exercise the system as a user-facing black box. They
must run against a complete demo deployment and verify externally observable
behavior across the web interface and Manager API, not merely individual
components.

Functional test coverage must at least cover:

- Every functional requirement in Section 5:
  - Load-balancer configuration and validation.
  - Backend health checks and threshold behavior.
  - HTTP data-plane forwarding and gateway failures.
  - Lifecycle operations and status reporting.
- Every section 6 interface requirement:
  - Versioned Manager REST operations and error envelopes.
  - JWT authentication, role and ownership enforcement.
  - Direct health endpoints and Monitoring reachability.
- Security and reliability behavior in Section 7:
  - Unauthorized access denial, CORS and HTTPS deployment behavior.
  - Secret and internal-error non-disclosure.
  - SSRF/network-policy enforcement and least-privilege runtime behavior.
  - Restart recovery and bounded in-flight request handling.
- Observability and non-functional requirements in Sections 8 and 9:
  - Correlated logs and status/health visibility.
  - Metrics and state transitions.
  - Resource limits and isolation between load-balancer instances.
- All MVP acceptance criteria in Section 10.

Functional tests must cover at least one successful and one failing scenario
for each externally visible operation and requirement category. A failure
scenario must assert the documented status, error, and system state; it must
not assert only that an exception or request failed.

### 11.4 Traceability and quality gates

The checked-in [Gherkin test requirements matrix](./gherkin/requirements.md)
defines stable `REQ-*` identifiers for system requirements verified by the
scenarios. Each scenario must carry the matching requirement tags. The
implementation must maintain an execution report or structured test registry
that records each requirement or acceptance criterion, test level, test
name/file, and pass/fail status. The requirements matrix is a traceability
baseline, not evidence that tests have passed.

Executable behavior scenarios are maintained under
[gherkin/](./gherkin/). Gherkin scenarios cover the lifecycle, authorization,
embedded login, reconciliation fencing, data-plane behavior, SSRF controls,
monitoring, web-interface behavior, and operational requirements.

The test suite must run in two stages:

1. Unit and integration tests on every change.
2. Functional tests against an isolated complete deployment before release.

A release is blocked if:

- Any unit or integration test fails.
- A Section 5 functional requirement or Section 10 acceptance criterion lacks
  a passing functional test.
- A Gherkin scenario contradicts a documented contract.
- A test suite depends on external internet availability.
- A test changes or deletes persistent test resources outside its isolated
  test environment.

Test output must record test name, component, scenario, and result. Flaky,
externally dependent, or nondeterministic tests are not acceptable as quality
gate evidence.

## 12. Out of scope for the MVP

- JWT or API-key authentication of proxied client requests.
- HTTPS/TLS termination and certificate lifecycle management.
- Algorithms other than round robin, including weighted or least-connections.
- TCP/UDP proxying.
- Advanced retries, circuit breaking, rate limiting, and WebSocket-specific
  behavior.
- Cross-cluster deployment and automatic external DNS or cloud load-balancer
  provisioning.

## 13. Design decisions

### Confirmed for the MVP

- The data plane is an HTTP reverse proxy. HTTPS termination and TCP/UDP
  forwarding are out of scope.
- Round robin is the only backend-selection algorithm. With multiple
  instances, selection order is local to each instance, not globally
  coordinated.
- The Manager owns desired configuration and lifecycle operations; Monitoring
  probes load balancers directly and reports health to the Manager.
- Every load balancer must be externally reachable through an ingress route
  that forwards traffic to its internal service.
- The operator configures the public address and base domain; the Manager does
  not require the Ingress controller to publish an external status address.
  When nip.io is selected, the hostname is
  `<load-balancer-id>.<public-ip>.nip.io`. Local Kind uses an explicit
  loopback address and wildcard local DNS, not one shared `localhost` host.
- Each load balancer actively health-checks its configured backends and sends
  traffic only to healthy backends.
- Authentication uses short-lived JWT bearer tokens, with `viewer` and `admin`
  roles and an embedded login implementation. The demo has one logical tenant,
  and each load balancer is owned by the user who created it. Ownership and
  role checks are enforced by the Manager on every operation.

## 14. Technologies used

This table is the single source of truth for implementation technology
selections. Update a row here when changing the stack; the requirements above
describe platform behavior and should remain independent of vendor-specific
APIs wherever possible. The UML diagrams use generic component names for the
same reason. `TBD` means no technology has been selected yet.

| Area | Current selection | Scope / status |
|---|---|---|
| Backend language | Go | Manager, load balancer runtime, and Monitoring |
| Container orchestration | Kubernetes | Runs and reconciles load balancer workloads |
| External ingress | Kubernetes Ingress API with F5 NGINX Ingress Controller | NGINX Open Source; maintained controller; standard Ingress resources |
| Demo hostname resolution | Operator-configured base domain; nip.io optional | Manager uses explicit public address/domain; local Kind uses wildcard local DNS |
| Control-plane API | REST-style HTTP API, JSON, HTTPS in production | Selected |
| Persistent storage | PostgreSQL | Stores desired state, observed state, and health history |
| Web interface | React + TypeScript + Vite | React Router for navigation and TanStack Query for Manager API state |
| Authentication | Embedded demo login issuing short-lived JWTs | Argon2id passwords, HttpOnly JWT cookie, readable signed CSRF cookie, Bearer-token support |
| Gherkin runner | Godog | Go-native Gherkin runner for integration and functional scenarios |

## 15. UML diagrams

The PlantUML source for the component architecture and core flows is in
[Diagrams.puml](./Diagrams.puml). It contains:

1. A component diagram showing platform boundaries and dependencies.
2. A control-plane sequence diagram for creating, updating, and deleting a
   load balancer.
3. A data-plane sequence diagram for proxying a client request and response.
4. A monitoring sequence diagram for direct health checks and failure
   reporting.