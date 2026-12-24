Feature: Embedded login

  Scenario: Login succeeds for an active admin
    Given an embedded admin account is active
    When the account submits its configured username and password
    Then the login succeeds
    And the response sets a Secure HttpOnly host-only session cookie
    And the response includes a CSRF token

  Scenario: Login rejects an invalid password generically
    Given an embedded account exists
    When the account submits an incorrect password
    Then the API returns 401
    And the response does not reveal whether the username exists

  Scenario: Cookie state change requires CSRF
    Given a user is authenticated with a session cookie
    When the user submits a create request without X-CSRF-Token
    Then the API returns 403

  Scenario: CSRF token remains available after page reload
    Given a user is authenticated with a session cookie
    And the readable signed CSRF cookie is present
    When the user reloads the web interface
    Then the interface reads the CSRF cookie
    And the next state-changing request includes X-CSRF-Token

  Scenario: Expired session is rejected
    Given a JWT session is more than 30 minutes old
    When the user retrieves a load balancer
    Then the API returns 401

  Scenario: Logout clears browser cookies but does not revoke copied token
    Given a valid bearer token was copied before logout
    When the user logs out from the browser
    Then the browser session cookies are cleared
    And the copied bearer token remains valid only until its expiry
