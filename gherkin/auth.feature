Feature: Embedded login

  @REQ-AUTH-01 @REQ-UI-04
  Scenario: Admin signs in through the web interface
    Given an admin is at the embedded login page
    When the admin submits the configured username and password
    Then the interface shows the authenticated admin view
    And the browser uses a host-only session cookie and CSRF token
    And the interface does not store a bearer token in web storage or a URL

  @REQ-AUTH-01
  Scenario: Login succeeds for an active admin
    Given an embedded admin account is active
    When the account submits its configured username and password
    Then the login succeeds
    And the response sets a Secure HttpOnly host-only session cookie
    And the response includes a CSRF token

  @REQ-AUTH-02
  Scenario Outline: Login failures do not reveal account validity
    Given login credentials are for "<credential_case>"
    When the login request is submitted
    Then the API returns 401
    And the response has the same generic error for every example

    Examples:
      | credential_case                    |
      | known username with wrong password |
      | unknown username                   |
      | inactive account with right password |

  @REQ-AUTH-02
  Scenario: Login is rate limited per username
    Given an account has five failed login attempts within one minute
    When another login attempt is made for that username
    Then the API returns 429
    And the response does not reveal whether the username exists
    When the configured one-minute rate-limit window expires
    Then a new login attempt is evaluated normally

  @REQ-AUTH-03
  Scenario: Authenticated identity endpoint returns local role
    Given an admin is authenticated
    When the admin requests GET "/api/v1/auth/me"
    Then the API returns the stable local user ID, role, and active status
    And the response does not contain the password or password hash

  @REQ-AUTH-03
  Scenario Outline: Invalid bearer token is rejected
    Given a bearer token has "<invalidity>"
    When the caller retrieves a load balancer
    Then the API returns 401
    And no resource data is returned

    Examples:
      | invalidity       |
      | malformed token  |
      | missing identity claim |
      | wrong issuer     |
      | wrong audience   |
      | invalid signature|
      | expired claims   |
      | inactive local user |

  @REQ-AUTH-03 @REQ-AUTH-06
  Scenario: Stale token role cannot elevate local viewer permissions
    Given a viewer has a valid token containing an old admin role claim
    And the viewer's current database role is "viewer"
    When the caller attempts to update a load balancer
    Then the API returns 403
    And the local database role remains authoritative

  @REQ-AUTH-04
  Scenario: Cookie state change requires CSRF
    Given a user is authenticated with a session cookie
    When the user submits a create request without X-CSRF-Token
    Then the API returns 403

  @REQ-AUTH-04
  Scenario: Cookie state change rejects an invalid CSRF token
    Given a user is authenticated with a session cookie
    When the user submits a create request with a missing, mismatched, or invalidly signed CSRF token
    Then the API returns 403
    And no load-balancer resource is created

  @REQ-AUTH-04
  Scenario: Bearer-authenticated state change does not require CSRF
    Given an admin has a valid bearer token
    When the admin creates a load balancer using Authorization Bearer authentication
    And the request has no cookie and no X-CSRF-Token
    Then the API accepts the request
    And it creates exactly one resource

  @REQ-AUTH-01 @REQ-AUTH-04
  Scenario: CSRF token remains available after page reload
    Given a user is authenticated with a session cookie
    And the readable signed CSRF cookie is present
    When the user reloads the web interface
    Then the interface reads the CSRF cookie
    And the next state-changing request includes X-CSRF-Token

  @REQ-AUTH-03
  Scenario: Expired session is rejected
    Given a JWT session is more than 30 minutes old
    When the user retrieves a load balancer
    Then the API returns 401

  @REQ-AUTH-05
  Scenario: Logout clears browser cookies but does not revoke copied token
    Given a valid bearer token was copied before logout
    When the user logs out from the browser
    Then the browser session cookies are cleared
    And the copied bearer token remains valid only until its expiry
