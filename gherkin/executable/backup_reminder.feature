# Source: app/js/feeds.js
# Implementation: app/js/feeds.js
# Executable: tests/js/backup-reminder.bdd.test.mjs
@executable @feeds
Feature: A reminder to back up the feeds comes only when the backup is out of date
  The feed list lives only on the device. A device that is not paired asks for a fresh OPML export once the last
  one is four months old and the followed feeds changed since. Nothing about it leaves the device.

  Rule: Due after four months, and only when the feeds changed

    Scenario Outline: Age of the last export
      Given my last export was <days> days ago
      And my feeds changed since
      Then the reminder is <due>

      Examples:
        | days | due     |
        | 119  | not due |
        | 120  | due     |
        | 400  | due     |

    Scenario: Unchanged feeds need no new backup
      Given my last export was 200 days ago
      And my feeds did not change since
      Then the reminder is not due

    Scenario: No state yet
      Given there is no backup state yet
      Then the reminder is not due

  Rule: What counts as a change

    Scenario: Order and titles do not matter, folders and addresses do
      Then the order of the feeds does not change the signature
      And a renamed feed does not change the signature
      And a feed moved to another folder changes the signature
      And an added feed changes the signature

  Rule: Some devices are never reminded

    Scenario: Snoozed with "Later"
      Given my last export was 200 days ago
      And my feeds changed since
      And I chose "Later" until tomorrow
      Then the reminder is not due

    Scenario: Snooze ended
      Given my last export was 200 days ago
      And my feeds changed since
      And I chose "Later" until yesterday
      Then the reminder is due

    Scenario: Paired devices back each other up
      Given my last export was 200 days ago
      And my feeds changed since
      And this device is paired
      Then the reminder is not due

    Scenario: Switched off in Settings
      Given my last export was 200 days ago
      And my feeds changed since
      And the reminder is switched off
      Then the reminder is not due

    Scenario: No feeds, nothing to back up
      Given my last export was 200 days ago
      And I follow no feeds
      Then the reminder is not due
