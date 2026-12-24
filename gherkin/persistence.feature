Feature: Persistence and migration contracts

  @REQ-DB-01
  Scenario Outline: Database migrations support fresh and upgraded databases
    Given an isolated PostgreSQL test database starts in state "<database_state>"
    When all Manager schema migrations are applied
    Then the database reaches the current schema version
    And required constraints and indexes are present
    And existing desired configuration is preserved

    Examples:
      | database_state              |
      | empty                       |
      | previous supported version  |

  @REQ-DB-02
  Scenario: Deleted resources remain as tombstones for the retention window
    Given a load balancer has completed deletion
    And the test clock is before the 24-hour tombstone retention deadline
    When the Manager checks the deleted resource
    Then the tombstone remains available for idempotent deletion handling
    When the test clock advances beyond the retention deadline
    And the retention job runs
    Then the expired tombstone is purged
    And no Kubernetes runtime resources remain
