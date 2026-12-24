Feature: Load balancer lifecycle

  Background:
    Given the demo platform is running in an isolated environment
    And the embedded login has an admin and a viewer account

  Scenario: Admin creates a load balancer
    Given an admin is authenticated
    And no active load balancer is named "payments"
    When the admin creates "payments" with two healthy HTTP backends
    Then the Manager returns 202
    And the resource has observed state "pending"
    And the resource has one stable platform ID

  Scenario: Viewer cannot create a load balancer
    Given a viewer is authenticated
    When the viewer creates "payments"
    Then the API returns 403
    And no load-balancer resource is created

  Scenario: Viewer cannot read another owner's resource
    Given an admin owns a load balancer
    And a viewer owns no load balancers
    When the viewer retrieves the admin's load balancer
    Then the API returns 404

  Scenario: Backend failure removes a backend from routing
    Given a load balancer has two healthy backends
    When one backend fails the configured unhealthy threshold
    Then the backend is excluded from round-robin routing
    And the load-balancer state is "degraded"

  Scenario: Backend recovery rejoins routing
    Given a backend is unhealthy
    When it passes the configured healthy threshold
    Then the backend rejoins round-robin routing
    And the load-balancer state can return to "ready"

  Scenario: Round robin distributes requests within one instance
    Given one load-balancer instance has two healthy backends
    When the instance receives four sequential requests
    Then each backend receives two requests

  Scenario: Manager restart restores desired state
    Given a load balancer has desired generation 4
    When the Manager restarts
    Then the Manager reconciles generation 4
    And it does not create duplicate Kubernetes resources

  Scenario: Stale reconcile cannot roll back a newer generation
    Given generation 5 is the current desired generation
    And a reconcile work item for generation 4 is delayed
    When the leader processes the delayed work item
    Then the generation 4 write is rejected
    And Kubernetes remains at generation 5 or advances beyond it
    And the database observed generation is not reduced

  Scenario: New Manager leader fences the previous leader
    Given Manager replica A held the leader Lease at epoch 7
    When replica B acquires the Lease at epoch 8
    And replica A attempts to reconcile generation 6
    Then its stale Lease epoch cannot overwrite the resources reconciled by B

  Scenario: Idempotent create returns the original resource
    Given an admin created "payments" with idempotency key "request-1"
    When the admin repeats the same request with the same key
    Then the API returns the original resource ID
    And no second load-balancer resource is created

  Scenario: Manager rejects a request body above its API limit
    Given an admin is authenticated
    When the admin sends a Manager API JSON body larger than 1 MiB
    Then the API returns 413
    And the request is rejected before JSON decoding

  Scenario: Proxy rejects a declared oversized client request
    Given a load balancer is ready
    When a client sends a request with Content-Length greater than 10 MiB
    Then the load balancer returns 413 before contacting a backend

  Scenario: Proxy rejects a declared oversized backend response
    Given a selected backend returns Content-Length greater than 10 MiB
    When the load balancer receives the backend headers
    Then it returns 502 without forwarding the backend response headers

  Scenario: Proxy terminates an oversized chunked response
    Given a backend begins a chunked response with no Content-Length
    When the response exceeds 10 MiB
    Then the load balancer closes the upstream and client connections
    And the client can detect that the response is incomplete

  Scenario: Backend destination cannot reach cloud metadata
    Given an admin configures a backend hostname resolving to a metadata address
    When the load balancer validates the address before connecting
    Then the destination is rejected
    And no request reaches the metadata address

  Scenario: Platform replica quota is enforced
    Given the deployment has reached its configured replica quota
    When an admin scales a load balancer beyond the quota
    Then the API returns 422 with a limit detail
    And the resource is not reported ready with fewer replicas than desired

  Scenario: Invalid update leaves current configuration running
    Given a load balancer exists
    And its current generation is 2
    When an admin submits a replacement with an unsupported backend scheme
    Then the API returns 422
    And generation 2 remains running

  Scenario: Stale update is rejected
    Given a load balancer is at generation 3
    When an admin updates it with If-Match for generation 2
    Then the API returns 412
    And the desired generation remains 3

  Scenario: Delete removes runtime resources
    Given an active load balancer exists
    When an admin deletes the load balancer
    Then the Manager returns 202
    And the resource enters state "deleting"
    And reconciliation removes its Deployment, Service, ConfigMap, and Ingress
    And the resource later enters state "deleted"
