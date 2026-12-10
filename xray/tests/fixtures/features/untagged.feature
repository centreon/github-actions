Feature: Placeholder feature

  @MON-1
  Scenario: Tagged scenario
    Given a user
    Then it works

  Scenario: Untagged scenario
    Given a user
    When it acts
    Then it works

  @ignore
  Scenario: Ignored scenario
    Given nothing
