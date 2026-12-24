Feature: Load balancer lifecycle

  Background:
    Given the demo platform is running in an isolated environment
    And the embedded login has an admin and a viewer account

  @REQ-API-01 @AC-01
  Scenario: Admin creates a load balancer
    Given an admin is authenticated
    And no active load balancer is named "payments"
    When the admin creates "payments" with two healthy HTTP backends
    Then the Manager returns 202
    And the resource has observed state "pending"
    And the resource has one stable platform ID

  @REQ-API-01 @AC-01
  Scenario: Provisioning reaches ready only after workload and route are ready
    Given an admin created a load balancer with one replica
    And its pod and Ingress route are not ready
    When the pod becomes ready but the Ingress route is not ready
    Then the resource is not reported as "ready"
    When the Ingress route becomes ready
    Then the resource becomes "ready"
    And its endpoint uses the configured public address and unique host

  @REQ-DP-08 @AC-02
  Scenario: Client reaches a load balancer through its unique Ingress host
    Given a load balancer is ready with a unique configured hostname
    And the test client resolves that hostname through a controlled local mapping
    When a client outside the runtime pod network requests the load balancer endpoint
    Then the Ingress routes the request to the correct load-balancer Service
    And a healthy backend receives the request and its response reaches the client

  @REQ-API-01
  Scenario: Failed provisioning is visible and does not report ready
    Given an admin created a load balancer
    And its workload cannot be scheduled
    When reconciliation reports a terminal deployment error
    Then the resource state is "failed"
    And the condition contains a safe reason and message
    And the resource is not reported as ready

  @REQ-AUTH-06 @AC-10
  Scenario: Viewer cannot create a load balancer
    Given a viewer is authenticated
    When the viewer creates "payments"
    Then the API returns 403
    And no load-balancer resource is created

  @REQ-AUTH-06 @AC-10
  Scenario Outline: Viewer cannot change owned resources
    Given a viewer owns a load balancer at generation 2
    When the viewer attempts to "<operation>" that load balancer
    Then the API returns 403
    And the resource configuration and generation remain unchanged

    Examples:
      | operation |
      | update    |
      | delete    |

  @REQ-AUTH-06 @AC-10
  Scenario: Anonymous caller cannot access the Manager API
    Given no user is authenticated
    When the caller lists load balancers
    Then the API returns 401
    And the response uses the standard error envelope

  @REQ-API-02
  Scenario: Admin lists and retrieves resources
    Given an admin owns two load balancers
    When the admin lists load balancers
    Then the API returns both resources
    And the admin can retrieve each resource by ID

  @REQ-API-02 @REQ-AUTH-06 @AC-10
  Scenario: Viewer can list and retrieve only owned resources
    Given a viewer owns one load balancer
    And an admin owns a different load balancer
    When the viewer lists load balancers
    Then the API returns only the viewer's resource
    And the viewer can retrieve that resource by ID

  @REQ-API-02
  Scenario: List pagination returns each visible resource once
    Given an admin owns three load balancers
    When the admin lists with limit 2 and follows the next cursor
    Then both pages contain all three resources exactly once
    And the cursor does not reveal a database offset or resource ID

  @REQ-AUTH-06 @AC-10
  Scenario: Viewer cannot read another owner's resource
    Given an admin owns a load balancer
    And a viewer owns no load balancers
    When the viewer retrieves the admin's load balancer
    Then the API returns 404

  @REQ-API-03 @AC-04
  Scenario: Valid update advances generation and applies one complete revision
    Given a ready load balancer is at generation 2
    When an admin replaces its configuration with If-Match generation 2
    Then the Manager returns 202 with generation 3
    And the active configuration is the complete generation 3 revision
    And no instance routes using a mixture of generations 2 and 3

  @REQ-AUTH-06 @REQ-API-03 @AC-10
  Scenario: Admin can manage a resource owned by another user
    Given a viewer owns a ready load balancer at generation 1
    When an admin replaces its configuration with If-Match generation 1
    Then the Manager returns 202 with generation 2
    And the viewer can still retrieve the resource

  @REQ-DP-03 @AC-03
  Scenario: Backend failure removes a backend from routing
    Given a load balancer has two healthy backends
    When one backend fails the configured unhealthy threshold
    Then the backend is excluded from round-robin routing
    And the load-balancer state is "degraded"

  @REQ-DP-03 @AC-03
  Scenario: Backend recovery rejoins routing
    Given a backend is unhealthy
    When it passes the configured healthy threshold
    Then the backend rejoins round-robin routing
    And the load-balancer state can return to "ready"

  @REQ-DP-01
  Scenario: Proxy forwards request and response without hop-by-hop headers
    Given a load balancer has one healthy backend that records received requests
    When a client sends a PUT to "/orders/42?expand=items" with a body and headers
    Then the backend receives the same method, path, query, body, and end-to-end headers
    And the backend receives the configured backend Host value
    And hop-by-hop headers are not forwarded
    And the client receives the backend status, body, and end-to-end response headers

  @REQ-DP-07
  Scenario: Load balancer accepts only its configured host
    Given a load balancer is configured for "payments.lb.localhost"
    When a client sends a request with Host "other.lb.localhost"
    Then the request is rejected
    And no backend receives the request

  @REQ-SEC-03
  Scenario: Client cannot spoof trusted forwarded headers
    Given a client sends X-Forwarded-For and X-Forwarded-Proto values of its choice
    When the request passes through the configured Ingress and load balancer
    Then the backend receives only forwarded values set by the trusted Ingress

  @REQ-DP-02 @AC-02
  Scenario: Round robin distributes requests within one instance
    Given one load-balancer instance has two healthy backends
    When the instance receives four sequential requests
    Then each backend receives two requests

  @REQ-DP-02
  Scenario: Round-robin state is isolated between instances
    Given two instances of one load balancer each have two healthy backends
    And each instance has received one request
    When each instance receives one more request
    Then each instance has independently sent one request to each backend

  @REQ-RECON-03 @AC-08
  Scenario: Manager restart restores desired state
    Given a load balancer has desired generation 4
    When the Manager restarts
    Then the Manager reconciles generation 4
    And it does not create duplicate Kubernetes resources

  @REQ-RECON-01
  Scenario: Stale reconcile cannot roll back a newer generation
    Given generation 5 is the current desired generation
    And Kubernetes already contains generation 5
    And the database observed generation is 5
    And a reconcile work item for generation 4 is delayed
    When the leader processes the delayed work item
    Then the stale work item is rejected before updating Kubernetes
    And Kubernetes desired-generation annotations remain at 5 or higher
    And the database observed generation remains 5 or higher

  @REQ-RECON-02
  Scenario: New Manager leader fences the previous leader
    Given Manager replica A held the leader Lease at epoch 7
    And replica B acquired the Lease at epoch 8 and reconciled generation 6
    When replica A attempts to reconcile generation 6 with epoch 7
    Then its stale epoch is rejected
    And Kubernetes objects retain controller epoch 8 or higher
    And the database observed generation is not reduced

  @REQ-API-05
  Scenario: Idempotent create returns the original resource
    Given an admin created "payments" with idempotency key "request-1"
    When the admin repeats the same request with the same key
    Then the API returns the original resource ID
    And no second load-balancer resource is created

  @REQ-API-05
  Scenario: Concurrent identical creates share one idempotent result
    Given no load balancer exists for idempotency key "request-2"
    When two identical create requests with that key arrive concurrently
    Then both responses identify the same load-balancer ID
    And exactly one load-balancer resource and one desired revision are stored

  @REQ-API-05
  Scenario: Reusing an idempotency key for different content conflicts
    Given an admin created "payments" with idempotency key "request-1"
    When the admin submits different configuration with the same key
    Then the API returns 409
    And the original resource and configuration remain unchanged

  @REQ-API-05
  Scenario: Active load-balancer names are unique without regard to case
    Given an active load balancer is named "Payments"
    When an admin creates a load balancer named "payments"
    Then the API returns 409
    And no second active resource is created

  @REQ-API-06
  Scenario: Repeated delete is idempotent
    Given a load balancer is already being deleted
    When an admin deletes it again
    Then the API returns 202
    And reconciliation removes its Deployment, Service, ConfigMap, and Ingress
    And the resource reaches "deleted" without duplicate cleanup effects

  @REQ-API-07
  Scenario: Manager rejects a request body above its API limit
    Given an admin is authenticated
    When the admin sends a Manager API JSON body larger than 1 MiB
    Then the API returns 413
    And the request is rejected before JSON decoding

  @REQ-API-07
  Scenario: Manager enforces its API limit for chunked request bodies
    Given an admin is authenticated
    When the admin streams a JSON body larger than 1 MiB without Content-Length
    Then the API returns 413
    And the request is rejected before JSON decoding

  @REQ-API-07
  Scenario: Manager accepts a request body at its API size limit
    Given an admin is authenticated
    When the admin submits a valid create request padded with JSON whitespace to exactly 1 MiB
    Then the API returns 202
    And exactly one load-balancer resource is created

  @REQ-DP-05
  Scenario: Proxy rejects a declared oversized client request
    Given a load balancer is ready
    When a client sends a request with Content-Length greater than 10 MiB
    Then the load balancer returns 413 before contacting a backend

  @REQ-DP-05
  Scenario: Proxy accepts a client request at the data-plane body limit
    Given a load balancer is ready and a backend can accept a 10 MiB request
    When a client sends a request body of exactly 10 MiB
    Then the backend receives the complete request body
    And the client receives the backend response

  @REQ-DP-05
  Scenario: Proxy terminates an oversized chunked client request
    Given a load balancer is ready and the client response has not started
    When a client streams a request body larger than 10 MiB without Content-Length
    Then the load balancer terminates the upstream request and returns 413
    And it does not retry the request

  @REQ-DP-05
  Scenario: Proxy rejects a declared oversized backend response
    Given a selected backend returns Content-Length greater than 10 MiB
    When the load balancer receives the backend headers
    Then it returns 502 without forwarding the backend response headers

  @REQ-DP-05
  Scenario: Proxy accepts a backend response at the data-plane body limit
    Given a selected backend returns a response body of exactly 10 MiB
    When the load balancer receives the response
    Then the client receives the complete response body
    And the response is not reported as truncated

  @REQ-DP-05
  Scenario: Proxy terminates an oversized chunked response
    Given a backend begins a chunked response with no Content-Length
    When the response exceeds 10 MiB
    Then the load balancer closes the upstream and client connections
    And the client can detect that the response is incomplete

  @REQ-DP-04 @AC-09
  Scenario: No healthy backend returns service unavailable
    Given a load balancer has no healthy backends
    When a client sends a request
    Then the load balancer returns 503
    And no backend receives the request

  @REQ-DP-04 @AC-09
  Scenario Outline: Backend connection or protocol failure returns a safe gateway error
    Given a load balancer selects a backend that "<failure>"
    When a client sends a request
    Then the load balancer returns 502
    And the response does not reveal the backend address or internal error
    And the failure is recorded with the request ID and load-balancer ID

    Examples:
      | failure                     |
      | resets the connection       |
      | returns malformed HTTP data |

  @REQ-DP-04 @AC-09
  Scenario: Backend deadline returns gateway timeout
    Given a selected backend does not complete its response within the configured request timeout
    When a client sends a request
    Then the load balancer returns 504 if the client response has not started
    And the request is not retried against another backend

  @REQ-DP-06
  Scenario Outline: Private and special-use backend addresses are blocked
    Given a backend hostname resolves to "<address_class>"
    When the load balancer validates the resolved address before dialing
    Then the connection is rejected
    And no request reaches the resolved address

    Examples:
      | address_class          |
      | IPv4 loopback          |
      | IPv4 private           |
      | IPv4 link-local        |
      | IPv4 cloud metadata    |
      | IPv4 multicast         |
      | IPv4 reserved          |
      | IPv4-mapped IPv6       |
      | IPv6 loopback          |
      | IPv6 unique-local      |
      | IPv6 link-local        |
      | IPv6 multicast         |
      | IPv6 unspecified       |

  @REQ-DP-06
  Scenario: Explicitly allowlisted demo destination can be used
    Given an operator has explicitly allowlisted a private demo backend address
    And the backend hostname resolves only to that allowlisted address
    When the load balancer validates and connects to the backend
    Then the connection is permitted by the configured exception
    And no other address is implicitly allowlisted

  @REQ-DP-06
  Scenario: DNS rebinding is checked again for each new connection
    Given a backend hostname first resolves to an allowed public address
    And the hostname later resolves to a prohibited private address
    When the load balancer opens a new connection
    Then it rejects the prohibited address
    And it does not reuse the earlier validation for the new connection

  @REQ-DP-06
  Scenario: Backend redirects are not followed
    Given a backend returns a redirect to a prohibited address
    When the load balancer receives the redirect
    Then it returns the backend redirect response without following it
    And no request reaches the redirect destination

  @REQ-DP-06
  Scenario: Health-check destinations are subject to SSRF validation
    Given a backend has a health-check URL resolving to a prohibited address
    When the load balancer performs the health check
    Then the connection is rejected before sending the probe
    And the backend is not considered healthy from that probe

  @REQ-API-08
  Scenario: Platform replica quota is enforced
    Given a load balancer is ready at the platform replica maximum of 3
    When an admin scales a load balancer beyond the quota
    Then the API returns 422 with a limit detail
    And the desired generation and replica count remain unchanged

  @REQ-API-08
  Scenario: Platform active-resource quota is enforced
    Given the platform has 20 active load balancers
    When an admin creates another load balancer
    Then the API returns 422 with a limit detail
    And no resource is created

  @REQ-API-04 @AC-05
  Scenario: Invalid update leaves current configuration running
    Given a load balancer exists
    And its current generation is 2
    When an admin submits a replacement with an unsupported backend scheme
    Then the API returns 422
    And the response contains a field-level error in the standard error envelope
    And the response does not expose internal details
    And generation 2 remains running

  @REQ-API-04
  Scenario: Stale update is rejected
    Given a load balancer is at generation 3
    When an admin updates it with If-Match for generation 2
    Then the API returns 412
    And the desired generation remains 3

  @REQ-MON-01 @AC-07
  Scenario: Monitoring probes instances and reports their health
    Given a load balancer has a running instance
    When Monitoring requests GET "/healthz" and GET "/readyz" directly from the instance
    Then the responses distinguish process health from readiness
    And Monitoring reports the instance and backend observations to the Manager
    And the Manager reflects sustained instance failures in observed state

  @REQ-MON-02
  Scenario: Duplicate health report is acknowledged without duplicate observations
    Given the Manager has stored a health report with report ID "report-1"
    When Monitoring resubmits the same report ID with the same canonical payload
    Then the Manager acknowledges the report
    And no duplicate health observations are stored

  @REQ-MON-02
  Scenario: Conflicting or stale health report cannot alter current status
    Given a load balancer is at desired generation 5
    And the Manager has stored report ID "report-1" for generation 5
    When Monitoring reuses "report-1" with a different payload
    Then the Manager returns 409
    When Monitoring submits an older report for generation 4
    Then the old observation is retained only as history
    And the current generation 5 status does not change

  @REQ-UI-01 @AC-01
  Scenario: Admin creates a load balancer from the web interface
    Given an admin is using the web interface
    When the admin submits a valid load-balancer configuration
    Then the interface shows the resource as pending
    And it later shows the ready state and externally reachable endpoint

  @REQ-UI-05 @REQ-API-03 @AC-04
  Scenario: Admin updates a load balancer from the web interface
    Given an admin is viewing a ready load balancer at generation 2
    When the admin replaces its backend configuration in the interface
    Then the interface shows the new desired generation 3
    And it shows the updated configuration after reconciliation

  @REQ-UI-05 @REQ-API-06 @AC-06
  Scenario: Admin deletes a load balancer from the web interface
    Given an admin is viewing an active load balancer
    When the admin confirms deletion in the interface
    Then the interface shows the resource as deleting
    And it later shows deletion complete

  @REQ-UI-02
  Scenario: Web interface displays validation errors safely
    Given an admin is using the web interface
    When the admin submits a backend URL with an unsupported scheme
    Then the interface shows the field-level validation message
    And it does not display secrets, stack traces, or raw backend errors

  @REQ-UI-03
  Scenario: Viewer sees only owned resources and no management actions
    Given a viewer is using the web interface
    And the viewer owns one load balancer
    And an admin owns a different load balancer
    When the viewer opens the load-balancer list
    Then only the viewer's resource is shown
    And create, update, and delete actions are not available

  @REQ-SEC-01
  Scenario: Deployed web interface and API use HTTPS
    Given the deployment has a certificate trusted by the isolated test client
    When the browser logs in and calls the Manager API over HTTPS
    Then the certificate is valid for the configured host
    And the session cookie has the Secure attribute

  @REQ-SEC-01
  Scenario Outline: Credentialed CORS is restricted to the configured UI origin
    Given the Manager allows origin "https://ui.demo.test"
    When a browser sends a credentialed CORS preflight from "<origin>"
    Then the response grants credentialed access "<allowed>"

    Examples:
      | origin                    | allowed |
      | https://ui.demo.test      | yes     |
      | https://attacker.test     | no      |

  @REQ-SEC-02
  Scenario: Runtime workload has only data-plane permissions
    Given a load balancer is deployed
    When the runtime pod and its network policies are inspected
    Then its service account cannot mutate Kubernetes resources
    And only the ingress controller can reach its data-plane listener
    And outbound connections are restricted to DNS and allowed backend destinations

  @REQ-REL-01
  Scenario: Graceful update drains bounded in-flight requests
    Given an instance is serving a request that completes within 10 seconds
    When an update replaces that instance
    Then the instance stops accepting new requests
    And the in-flight request completes during the drain period
    And the old instance is terminated no later than 10 seconds after draining begins

  @REQ-REL-02
  Scenario: One load balancer failure does not stop another load balancer
    Given two load balancers have independent workloads and healthy backends
    When every instance of the first load balancer fails
    Then requests to the first load balancer receive its documented failure response
    And the second load balancer continues to serve requests

  @REQ-OBS-01
  Scenario: Requests and failures are observable without logging secrets
    Given a request with a request ID reaches a load balancer
    When the selected backend returns a connection failure
    Then the response and structured log are correlated by load-balancer ID and request ID
    And metrics reflect the request, response status, latency, and backend failure
    And logs contain neither the request body nor credentials or tokens

  @REQ-API-06 @AC-06
  Scenario: Delete removes runtime resources
    Given an active load balancer exists
    When an admin deletes the load balancer
    Then the Manager returns 202
    And the resource enters state "deleting"
    And reconciliation removes its Deployment, Service, ConfigMap, and Ingress
    And the resource later enters state "deleted"
