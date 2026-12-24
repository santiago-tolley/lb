# Gherkin test requirements

This file defines the testable system requirements represented by the Gherkin
scenarios in this directory. Each requirement has a stable ID used as a tag on
its scenario(s). The requirements refine the contracts in
[Specification.md](../Specification.md),
[Interfaces.md](../Interfaces.md), and
[Deployment.md](../Deployment.md); they do not replace those documents.

The scenarios are integration tests by default. `REQ-UI-01` through
`REQ-UI-05`, `REQ-SEC-01`, and the browser behavior in `REQ-AUTH-01` and
`REQ-AUTH-04` must also run as functional tests against the complete isolated
demo. The Gherkin scenario names and files in each row are the test-name/file
trace.

The scenarios specify required behavior, not evidence that the behavior
currently works. The Gherkin runner and step definitions have not yet been
implemented. Record an actual pass/fail result in CI or a test report after
the scenarios are executable; do not treat the status below as a test result.

## Authentication and authorization

| ID | Testable system requirement | Source | Gherkin scenarios | Status |
|---|---|---|---|---|
| REQ-AUTH-01 | Active embedded accounts can log in; browser sessions use Secure, HttpOnly, host-only cookies and a CSRF token that remains available after reload. | Specification 6.1; Interfaces 3.1 | `auth.feature`: Admin signs in through the web interface; Login succeeds for an active admin; CSRF token remains available after page reload | Not run — runner/step definitions not implemented |
| REQ-AUTH-02 | Unknown, inactive, and invalid-password login attempts have the same generic failure; the fifth-failure-per-minute policy returns 429 when exceeded. | Specification 6.1; Interfaces 3.1 | `auth.feature`: Login failures do not reveal account validity; Login is rate limited per username | Not run — runner/step definitions not implemented |
| REQ-AUTH-03 | Manager validates JWT claims and expiry, rejects invalid tokens and inactive users, exposes only the active local identity from `/auth/me`, and does not use stale token role claims for authorization. | Specification 6.1 and 7; Interfaces 3.1 | `auth.feature`: Authenticated identity endpoint returns local role; Invalid bearer token is rejected; Stale token role cannot elevate local viewer permissions; Expired session is rejected | Not run — runner/step definitions not implemented |
| REQ-AUTH-04 | Cookie-authenticated state changes require a valid CSRF token; bearer-authenticated requests do not require CSRF. | Specification 6.1; Interfaces 3.1 | `auth.feature`: Cookie state change requires CSRF; Cookie state change rejects an invalid CSRF token; Bearer-authenticated state change does not require CSRF; CSRF token remains available after page reload | Not run — runner/step definitions not implemented |
| REQ-AUTH-05 | Logout clears browser session cookies but does not claim to revoke copied bearer tokens before expiry. | Specification 6.1; Interfaces 3.1 | `auth.feature`: Logout clears browser cookies but does not revoke copied token | Not run — runner/step definitions not implemented |
| REQ-AUTH-06 | Anonymous callers are denied; viewers can read only their own resources and cannot mutate resources; admins can manage resources across the demo tenant. | Specification 6.1; Interfaces 3.1 and 3.3 | `load-balancer.feature`: Anonymous caller cannot access the Manager API; Viewer cannot create a load balancer; Viewer cannot change owned resources; Viewer can list and retrieve only owned resources; Viewer cannot read another owner's resource; Admin can manage a resource owned by another user; Viewer sees only owned resources and no management actions. `auth.feature`: Stale token role cannot elevate local viewer permissions | Not run — runner/step definitions not implemented |

## Manager API and lifecycle

| ID | Testable system requirement | Source | Gherkin scenarios | Status |
|---|---|---|---|---|
| REQ-API-01 | Create returns an asynchronous pending resource with a stable ID; the resource becomes ready only when its workload and route are ready, and provisioning failures are visible without falsely reporting readiness. | Specification 5.4; Interfaces 3.2 and 3.3 | `load-balancer.feature`: Admin creates a load balancer; Provisioning reaches ready only after workload and route are ready; Failed provisioning is visible and does not report ready | Not run — runner/step definitions not implemented |
| REQ-API-02 | Authorized users can list and retrieve visible resources; pagination uses an opaque cursor and returns each visible resource exactly once. | Interfaces 3.2 and 3.3 | `load-balancer.feature`: Admin lists and retrieves resources; Viewer can list and retrieve only owned resources; List pagination returns each visible resource once; Viewer cannot read another owner's resource | Not run — runner/step definitions not implemented |
| REQ-API-03 | A valid replacement advances the generation and applies a complete revision atomically; an admin can manage another user's resource. | Specification 5.1; Interfaces 3.2 and 3.3 | `load-balancer.feature`: Valid update advances generation and applies one complete revision; Admin can manage a resource owned by another user | Not run — runner/step definitions not implemented |
| REQ-API-04 | Invalid configurations are rejected with a field-level validation response and leave the active revision unchanged; stale `If-Match` updates return 412 without changing desired state. | Specification 5.1; Interfaces 3.3 and 3.4 | `load-balancer.feature`: Invalid update leaves current configuration running; Stale update is rejected; Web interface displays validation errors safely | Not run — runner/step definitions not implemented |
| REQ-API-05 | Repeated creates with the same idempotency key and request return the original resource; changed content with that key conflicts; active names are unique case-insensitively. | Interfaces 3.3 and DatabaseSchema 5 | `load-balancer.feature`: Idempotent create returns the original resource; Concurrent identical creates share one idempotent result; Reusing an idempotency key for different content conflicts; Active load-balancer names are unique without regard to case | Not run — runner/step definitions not implemented |
| REQ-API-06 | Delete is asynchronous and idempotent; reconciliation removes all managed runtime resources and eventually leaves a deleted tombstone. | Specification 5.4; Interfaces 3.3; DatabaseSchema 5 | `load-balancer.feature`: Repeated delete is idempotent; Delete removes runtime resources | Not run — runner/step definitions not implemented |
| REQ-API-07 | Manager JSON bodies over 1 MiB are rejected with 413 before decoding, whether length is declared or the body is streamed; exactly 1 MiB is permitted through the size check. | Specification 5.1; Interfaces 3.3 | `load-balancer.feature`: Manager rejects a request body above its API limit; Manager enforces its API limit for chunked request bodies; Manager accepts a request body at its API size limit | Not run — runner/step definitions not implemented |
| REQ-API-08 | The Manager enforces the documented per-resource replica and platform active-resource quotas without committing an over-limit desired state. | Specification 9.1; Deployment 8 | `load-balancer.feature`: Platform replica quota is enforced; Platform active-resource quota is enforced | Not run — runner/step definitions not implemented |
| REQ-DB-01 | Fresh and supported-upgrade migrations reach the current schema while preserving existing desired configuration and enforcing required constraints/indexes. | DatabaseSchema 3 and 5 | `persistence.feature`: Database migrations support fresh and upgraded databases | Not run — runner/step definitions not implemented |
| REQ-DB-02 | Deleted resources remain as tombstones through the 24-hour retention window for idempotent handling, then are purged without leaving runtime resources. | Specification 5.4 and 9.2; DatabaseSchema 5 and 7 | `persistence.feature`: Deleted resources remain as tombstones for the retention window | Not run — runner/step definitions not implemented |

## Reconciliation and observed health

| ID | Testable system requirement | Source | Gherkin scenarios | Status |
|---|---|---|---|---|
| REQ-RECON-01 | A delayed reconciliation for an older generation cannot reduce Kubernetes desired-generation markers or database observed generation after a newer generation is applied. | Interfaces 5; DatabaseSchema 5 | `load-balancer.feature`: Stale reconcile cannot roll back a newer generation | Not run — runner/step definitions not implemented |
| REQ-RECON-02 | A former Manager leader with an older Lease epoch cannot overwrite resources reconciled by the current leader or regress observed generation. | Interfaces 5; Deployment 9 | `load-balancer.feature`: New Manager leader fences the previous leader | Not run — runner/step definitions not implemented |
| REQ-RECON-03 | Manager restart restores the persisted desired generation and converges without duplicate Kubernetes resources. | Specification 10; Interfaces 5; DatabaseSchema 5 | `load-balancer.feature`: Manager restart restores desired state | Not run — runner/step definitions not implemented |
| REQ-MON-01 | Monitoring probes each load-balancer instance directly at `/healthz` and `/readyz`, distinguishes process health from readiness, reports observations to the Manager, and sustained failures affect observed state. | Specification 4.4 and 10; Interfaces 7 and 8 | `load-balancer.feature`: Monitoring probes instances and reports their health | Not run — runner/step definitions not implemented |
| REQ-MON-02 | Health reports are deduplicated by ID and payload; conflicting reuse is rejected, while stale-generation observations cannot change current status. | Interfaces 8; DatabaseSchema 5 | `load-balancer.feature`: Duplicate health report is acknowledged without duplicate observations; Conflicting or stale health report cannot alter current status | Not run — runner/step definitions not implemented |

## Data plane and backend safety

| ID | Testable system requirement | Source | Gherkin scenarios | Status |
|---|---|---|---|---|
| REQ-DP-01 | The proxy forwards method, path, query, body, and applicable end-to-end headers, removes hop-by-hop headers, sets the backend Host appropriately, and returns backend status/body. | Specification 5.3; Interfaces 9 | `load-balancer.feature`: Proxy forwards request and response without hop-by-hop headers | Not run — runner/step definitions not implemented |
| REQ-DP-02 | Round robin distributes requests among healthy backends independently within each load-balancer instance. | Specification 4.3 and 5.3; Interfaces 9 | `load-balancer.feature`: Round robin distributes requests within one instance; Round-robin state is isolated between instances | Not run — runner/step definitions not implemented |
| REQ-DP-03 | Backend health thresholds exclude unhealthy backends and re-enable recovered backends only after the configured success threshold. | Specification 5.2; Interfaces 9 | `load-balancer.feature`: Backend failure removes a backend from routing; Backend recovery rejoins routing | Not run — runner/step definitions not implemented |
| REQ-DP-04 | No healthy backend returns 503, an upstream connection/protocol failure returns 502, and a request deadline returns 504 where a response can still be replaced; errors do not expose internal backend details, failures are recorded, and requests are not retried. | Specification 5.2 and 5.3; Interfaces 3.4 and 9 | `load-balancer.feature`: No healthy backend returns service unavailable; Backend connection or protocol failure returns a safe gateway error; Backend deadline returns gateway timeout | Not run — runner/step definitions not implemented |
| REQ-DP-05 | Data-plane request and response bodies are limited to 10 MiB with the documented declared-length and streamed-body behavior; the exact boundary is accepted, incomplete streamed responses are detectable, and requests are not retried. | Specification 5.1 and 5.3; Interfaces 3.4 and 9 | `load-balancer.feature`: Proxy rejects a declared oversized client request; Proxy accepts a client request at the data-plane body limit; Proxy terminates an oversized chunked client request; Proxy rejects a declared oversized backend response; Proxy accepts a backend response at the data-plane body limit; Proxy terminates an oversized chunked response | Not run — runner/step definitions not implemented |
| REQ-DP-06 | Backend and health-check connections reject prohibited IPv4/IPv6 destinations, validate DNS results for each new connection, pin validated addresses, and do not follow redirects; explicit operator exceptions apply only to the named destination. | Specification 7; Interfaces 9; Deployment 9 | `load-balancer.feature`: Private and special-use backend addresses are blocked; DNS rebinding is checked again for each new connection; Backend redirects are not followed; Health-check destinations are subject to SSRF validation; Explicitly allowlisted demo destination can be used | Not run — runner/step definitions not implemented |
| REQ-DP-07 | A load-balancer instance serves requests only for its configured host. | Interfaces 9; Specification 7 | `load-balancer.feature`: Load balancer accepts only its configured host | Not run — runner/step definitions not implemented |
| REQ-DP-08 | A client outside the runtime pod network can reach the correct load balancer through its unique Ingress hostname and receive the backend response. | Specification 10; Interfaces 5 and 9; Deployment 3 and 5 | `load-balancer.feature`: Client reaches a load balancer through its unique Ingress host | Not run — runner/step definitions not implemented |

## Web interface

| ID | Testable system requirement | Source | Gherkin scenarios | Status |
|---|---|---|---|---|
| REQ-UI-01 | The admin can create a load balancer through the web interface and observe pending-to-ready status and its endpoint. | Specification 10 and 11.2; Interfaces 3 | `load-balancer.feature`: Admin creates a load balancer from the web interface | Not run — runner/step definitions not implemented |
| REQ-UI-02 | The web interface presents validation errors safely without exposing secrets, stack traces, or raw backend errors. | Specification 11.2; Interfaces 3.4 | `load-balancer.feature`: Web interface displays validation errors safely | Not run — runner/step definitions not implemented |
| REQ-UI-03 | The viewer interface shows only owned resources and does not offer unauthorized create, update, or delete actions. | Specification 6.1; Interfaces 3.1 | `load-balancer.feature`: Viewer sees only owned resources and no management actions | Not run — runner/step definitions not implemented |
| REQ-UI-04 | An admin can sign in through the web interface without the UI storing bearer tokens in browser storage or URLs. | Specification 6.1 and 7; Interfaces 3.1 | `auth.feature`: Admin signs in through the web interface | Not run — runner/step definitions not implemented |
| REQ-UI-05 | An admin can update and delete a resource through the web interface and observe the resulting generation and lifecycle status. | Specification 5.4 and 11.2; Interfaces 3 | `load-balancer.feature`: Admin updates a load balancer from the web interface; Admin deletes a load balancer from the web interface | Not run — runner/step definitions not implemented |
| REQ-SEC-01 | Deployed browser/API traffic uses configured HTTPS, Secure session cookies, and credentialed CORS only for the configured web-interface origin. | Specification 7; Interfaces 3; Deployment 3 | `load-balancer.feature`: Deployed web interface and API use HTTPS; Credentialed CORS is restricted to the configured UI origin | Not run — runner/step definitions not implemented |
| REQ-SEC-02 | Runtime pods have no Kubernetes mutation permissions and network policy restricts ingress and egress to documented peers/destinations. | Specification 7; Deployment 9 | `load-balancer.feature`: Runtime workload has only data-plane permissions | Not run — runner/step definitions not implemented |
| REQ-SEC-03 | Client-supplied forwarded headers cannot override values trusted from the configured Ingress. | Specification 7; Interfaces 9 | `load-balancer.feature`: Client cannot spoof trusted forwarded headers | Not run — runner/step definitions not implemented |
| REQ-REL-01 | Workload replacement stops new traffic to the old instance and drains in-flight requests for no more than the configured 10 seconds. | Specification 7 and 9.2; Interfaces 6 | `load-balancer.feature`: Graceful update drains bounded in-flight requests | Not run — runner/step definitions not implemented |
| REQ-REL-02 | Failure of one load balancer does not prevent an independent load balancer from serving traffic. | Specification 9 | `load-balancer.feature`: One load balancer failure does not stop another load balancer | Not run — runner/step definitions not implemented |
| REQ-OBS-01 | Request count, status, latency, and backend failures are observable; structured logs correlate load-balancer and request IDs without recording request bodies or credentials. | Specification 7 and 8; Interfaces 1 and 9 | `load-balancer.feature`: Requests and failures are observable without logging secrets | Not run — runner/step definitions not implemented |

## MVP acceptance-criteria trace

The `@AC-*` tags connect scenarios to the acceptance criteria in
Specification section 10. Each acceptance criterion below has at least one
scenario tag in addition to its `@REQ-*` requirement tag.

| Acceptance criterion | Requirement IDs and tagged scenarios |
|---|---|
| AC-01 | `REQ-API-01`: Admin creates a load balancer; Provisioning reaches ready only after workload and route are ready. `REQ-UI-01`: Admin creates a load balancer from the web interface. |
| AC-02 | `REQ-DP-08`: Client reaches a load balancer through its unique Ingress host. `REQ-DP-02`: Round robin distributes requests within one instance. |
| AC-03 | `REQ-DP-03`: Backend failure removes a backend from routing; Backend recovery rejoins routing. |
| AC-04 | `REQ-API-03`: Valid update advances generation and applies one complete revision. |
| AC-05 | `REQ-API-04`: Invalid update leaves current configuration running. |
| AC-06 | `REQ-API-06`: Delete removes runtime resources. |
| AC-07 | `REQ-MON-01`: Monitoring probes instances and reports their health. |
| AC-08 | `REQ-RECON-03`: Manager restart restores desired state. |
| AC-09 | `REQ-DP-04`: No healthy backend returns service unavailable; Backend connection or protocol failure returns a safe gateway error; Backend deadline returns gateway timeout. |
| AC-10 | `REQ-AUTH-06`: Viewer cannot create a load balancer; Viewer cannot change owned resources; Anonymous caller cannot access the Manager API; Viewer can list and retrieve only owned resources; Viewer cannot read another owner's resource; Admin can manage a resource owned by another user. |

## Running and maintaining the trace

- A scenario must carry every `@REQ-*` tag whose requirement it verifies.
- Scenarios verifying a Specification section 10 acceptance criterion must
  also carry its `@AC-*` tag.
- Every ID in this matrix must appear on at least one executable Gherkin
  scenario; add or update the matrix whenever a requirement or scenario changes.
- The test runner must report each requirement ID, scenario name, test level,
  and pass/fail result. Until runner and step definitions exist, the status
  column explicitly remains “Not run”.
- These scenarios primarily verify integration contracts. The unit-test edge
  cases and full-deployment functional-test obligations remain as specified in
  [Specification.md](../Specification.md#11-test-plan); passing this matrix
  alone does not satisfy those test levels.
