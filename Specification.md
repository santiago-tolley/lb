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

### 5.3 Data-plane behavior

- Forward HTTP method, path, query, body, and applicable headers to the chosen
  backend.
- Do not forward hop-by-hop headers as end-to-end headers.
- Return backend responses to the client without changing their status or body,
  except for documented proxy-generated headers.
- Use the configured timeout and return a gateway timeout if the backend does
  not respond in time.
- If no backend is healthy or a selected backend fails, return a gateway error
  and log the failure without exposing internal details to the client.
- Support streamed request/response bodies within the MVP's documented size
  and timeout limits; buffering behavior and limits must be explicit.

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
JWT bearer tokens issued by a demo identity provider or an embedded demo
login. JWT validation must verify the issuer, audience, signature, and
expiry. Its representation format is specified in the technology choices.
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
  tokens issued for a demo identity provider or embedded demo login.
- Validate JWT issuer, audience, signature, expiry, and required identity
  claims. Reject missing or expired credentials consistently.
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

Specific service-level objectives must be agreed before production launch. The
implementation must nonetheless:

- Avoid a single failed load balancer instance taking down other load balancers.
- Support horizontal scaling of the Manager and Monitoring components without
  duplicate conflicting work.
- Use bounded timeouts, retries, and resource consumption.
- Document supported scale limits, request-size limits, and expected
  availability.
- Provide database backup and restore procedures.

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

## 11. Out of scope for the MVP

- JWT or API-key authentication of proxied client requests.
- HTTPS/TLS termination and certificate lifecycle management.
- Algorithms other than round robin, including weighted or least-connections.
- TCP/UDP proxying.
- Advanced retries, circuit breaking, rate limiting, and WebSocket-specific
  behavior.
- Cross-cluster deployment and automatic external DNS or cloud load-balancer
  provisioning.

## 12. Design decisions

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
- Demo hostnames are generated as `<load-balancer-id>.<ingress-ip>.nip.io`
  once the Ingress IP is known. The Manager stores the hostname and configures
  it as the Ingress host; nip.io resolves it to that IP without requiring
  platform-managed DNS records. For local-only deployments, use a
  `localhost` hostname or a local hosts-file/DNS entry. Production DNS uses a
  domain controlled by the operator.
- Each load balancer actively health-checks its configured backends and sends
  traffic only to healthy backends.
- Authentication uses short-lived JWT bearer tokens, with `viewer` and `admin`
  roles. The demo has one logical tenant, and each load balancer is owned by
  the user who created it. Ownership and role checks are enforced by the
  Manager on every operation.

### Open decisions

- What are the default replica count, resource limits, timeout limits, and
  configuration/history retention policy?
- What default backend probe interval, timeout, and success/failure thresholds
  should the platform use?
- What request/response streaming and maximum-body behavior is required?
- What service-level objectives are required for production?

## 13. Technologies used

This table is the single source of truth for implementation technology
selections. Update a row here when changing the stack; the requirements above
describe platform behavior and should remain independent of vendor-specific
APIs wherever possible. The UML diagrams use generic component names for the
same reason. `TBD` means no technology has been selected yet.

| Area | Current selection | Scope / status |
|---|---|---|
| Backend language | Go | Manager, load balancer runtime, and Monitoring |
| Container orchestration | Kubernetes | Runs and reconciles load balancer workloads |
| External ingress | Kubernetes Ingress API; controller TBD | Routes external traffic to each load balancer service |
| Demo hostname resolution | nip.io | Generated hostname embeds the Ingress IP; demo convenience only, not for production |
| Control-plane API | REST-style HTTP API, JSON, HTTPS in production | Selected |
| Persistent storage | PostgreSQL | Stores desired state, observed state, and health history |
| Web interface | TBD | Framework and build tooling not selected |
| Authentication | JWT bearer tokens; demo identity provider or embedded demo login | Short-lived tokens; issuer, audience, signature, and expiry validated |

## 14. UML diagrams

The PlantUML source for the component architecture and core flows is in
[Diagrams.puml](./Diagrams.puml). It contains:

1. A component diagram showing platform boundaries and dependencies.
2. A control-plane sequence diagram for creating, updating, and deleting a
   load balancer.
3. A data-plane sequence diagram for proxying a client request and response.
4. A monitoring sequence diagram for direct health checks and failure
   reporting.