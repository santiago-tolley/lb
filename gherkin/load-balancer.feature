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
