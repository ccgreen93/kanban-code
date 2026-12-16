Feature: Machine policy
  As a developer with work and personal machines
  I want each project to list the machines it may run on
  So that a personal project never runs on my work workstation and a work project never runs on a personal server

  Background:
    Given the Kanban Code application is running
    And the ssh machines "cloud-ws" and "home-server" are configured
    And "mac" is the name of this Mac in every list

  # ── The rule ──

  Scenario: A project lists the machines it may run on
    Given the project "payments" allows "mac" and "cloud-ws"
    Then "payments" may run on this Mac
    And "payments" may run on "cloud-ws"
    And "payments" may not run on "home-server"

  Scenario: Names are compared without case
    Given the project "payments" allows "Cloud-WS"
    Then "payments" may run on "cloud-ws"

  Scenario: An empty list allows nothing
    Given the project "payments" allows no machine
    Then "payments" may not run on this Mac
    And "payments" may not run on "cloud-ws"

  Scenario: A settings file written before the policy has no list
    Given a settings.json whose projects have no "allowedMachines"
    When the app reads it
    Then every project is unrestricted
    And nothing is rewritten until a machine setting is edited

  Scenario: Only a project without a list may use a machine that does not exist yet
    Given the project "payments" allows "mac"
    Then "payments" may not run on a new boxd machine

  # ── Enforcement ──
  # One helper decides; every way of starting a card asks it and fails closed.

  Scenario Outline: A launch on a machine the project does not allow is refused
    Given the project "payments" allows only "cloud-ws"
    When <action> puts a card of "payments" on "home-server"
    Then nothing starts on "home-server"
    And the card shows that "payments" is not allowed to run on "home-server"
    And the refusal is written to the log as a warning
    And the card is not started anywhere else

    Examples:
      | action                                              |
      | the New Task or launch dialog                       |
      | a resume of a card                                  |
      | a move of a card to the machine                     |
      | a handover of a card to a peer master on the machine |
      | a first launch handed to a peer master on the machine |
      | the machine field of POST /v1/tasks                 |
      | the machine preparation of an ssh or boxd machine   |

  Scenario: A launch on this Mac is refused for a project that does not list it
    Given the project "payments" allows only "cloud-ws"
    When a card of "payments" is launched with no machine named
    And the defaults would run it on this Mac
    Then it is refused instead of running on this Mac

  Scenario: The API answers 403 and creates no card
    Given the project "payments" allows only "cloud-ws"
    When POST /v1/tasks names the machine "home-server"
    Then the answer is 403
    And no card is created

  Scenario: A peer master is named by its name or its id
    Given a peer master "home-box" runs on "home-server"
    And the project "payments" allows only "cloud-ws"
    When a card of "payments" is moved to the peer by its machine id
    Then the move is refused

  Scenario: The last line of defence reads the settings itself
    Given the board still shows "payments" without a list
    And settings.json says "payments" allows only "mac"
    When a card of "payments" is launched on "home-server"
    Then the launch fails with the refusal

  Scenario: A card on a machine its project no longer allows is not moved silently
    Given a card of "payments" runs on "cloud-ws"
    And "payments" no longer allows "cloud-ws"
    When I open the resume dialog
    Then it warns that the project no longer allows "cloud-ws"
    And "cloud-ws" is not offered
    And resuming on "cloud-ws" is refused until I pick an allowed machine

  # ── Project settings ──

  Scenario: Project settings tick the machines of a project
    When I edit the project "payments" in Settings > Projects
    Then I see a checklist of this Mac and every machine
    And a picker for the default machine lists only the ticked machines

  Scenario: The machine editor ticks the projects of a machine
    When I open the ssh machine "cloud-ws" in Settings > Remote
    Then I see a "Projects" checklist of all projects
    And "Select all" ticks every project for the machine
    And "Select none" unticks every project for the machine
    And nothing is stored on the machine

  Scenario: Both screens show the same setting
    Given the project sheet of "payments" and the machine editor of "cloud-ws" are both open
    When I untick "cloud-ws" on the project sheet
    Then "payments" is unticked in the "Projects" checklist of "cloud-ws"
    When I tick "payments" in the "Projects" checklist of "cloud-ws"
    Then "cloud-ws" is ticked on the project sheet of "payments"

  # ── Lists are written explicitly ──

  Scenario: The first edit gives every unrestricted project an explicit list
    Given the projects "payments" and "blog" have no list
    When I untick "cloud-ws" for "payments"
    Then "payments" allows "mac" and "home-server"
    And "blog" allows "mac", "cloud-ws" and "home-server"

  Scenario: A new machine starts with no project ticked
    Given the projects "payments" and "blog" have no list
    When I add the ssh machine "work-ws"
    Then no project may run on "work-ws"
    And "payments" and "blog" keep every machine they could use before

  Scenario: A renamed machine keeps its projects
    Given "payments" allows "cloud-ws" and has it as its default machine
    When I rename the ssh machine "cloud-ws" to "work-ws"
    Then "payments" allows "work-ws" and has it as its default machine

  Scenario: A removed machine leaves every list
    Given "payments" allows "cloud-ws"
    When I remove the ssh machine "cloud-ws"
    Then "payments" no longer lists "cloud-ws"
    And a machine added later under that name starts with no project ticked

  Scenario: A project sheet that was open does not bring an old list back
    Given the sheet of "payments" was opened before its machines changed
    When I save the sheet
    Then the machines of "payments" are the ones set meanwhile

  # ── Dialogs ──

  Scenario: Dialogs list only the allowed machines
    Given the project "payments" allows "mac" and "cloud-ws"
    When I open the New Task or launch dialog for "payments"
    Then "Run on" offers "This Mac" and "cloud-ws"

  Scenario: The default machine opens first
    Given "payments" allows "mac", "cloud-ws" and "home-server" with default machine "cloud-ws"
    And I launched "payments" on "home-server" last time
    When I open the New Task dialog for "payments"
    Then "Run on" is "cloud-ws"

  Scenario: A remembered machine the project lost is dropped
    Given I launched "payments" on "home-server" last time
    And "payments" no longer allows "home-server"
    When I open the New Task dialog for "payments"
    Then "home-server" is neither offered nor selected
