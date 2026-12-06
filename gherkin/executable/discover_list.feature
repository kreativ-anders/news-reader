# Source: tools/discover-feeds.json, tools/build-i18n.php, tools/discover-render.php, feeds.html
# Implementation: tools/discover-render.php
# Executable: tests/js/discover-list.bdd.test.mjs
@executable @site
Feature: The curated feed list follows a few simple rules
  tools/discover-feeds.json is the only source of the list on feeds.html. These rules keep it complete and make
  sure every language page offers exactly its own feeds, each linked to the app with its address encoded.

  Rule: Every entry is complete

    Scenario: Topic, name, site and a secure address
      Given the curated feed list
      Then every feed has a known topic, a name, a site and an https address

    Scenario: No address twice in one language
      Given the curated feed list
      Then no address appears twice within a language

    Scenario: YouTube entries are video feeds of a channel
      Given the curated feed list
      Then every YouTube feed is a channel video feed

    Scenario: The check date is a real day, not in the future
      Given the curated feed list
      Then its check date is a valid day up to today

    Scenario Outline: Every language has three sources per topic
      Given the curated feed list
      Then "<lang>" has 3 feeds in every topic

      Examples:
        | lang |
        | en   |
        | de   |
        | fr   |
        | it   |
        | es   |

    Scenario: At most one paid entry per topic
      Given the curated feed list
      Then "sponsored" is true or missing, and no language has two sponsored feeds in one topic

  Rule: Paid entries are marked and never on top

    Scenario: A paid entry stands last, with its label
      Given a German list with a paid tech feed first and two free ones
      When the list is rendered
      Then the paid feed is the last tech entry
      And it shows the label "Anzeige"
      And its Add button is named "Paid Tech (Anzeige) zu News hinzufügen"

    Scenario: Two paid entries in one topic stop the build
      Given a German list with two paid tech feeds
      When the list is rendered
      Then the build stops with "more than one sponsored feed"

  Rule: Each page offers exactly its list

    Scenario Outline: Add links lead into the app
      Given the page "<page>"
      Then every "<lang>" feed has an Add link to "<app>?add=" with its address encoded
      And it has no other Add links
      And every Add link has a name of its own

      Examples:
        | page          | lang | app     |
        | feeds.html    | en   | app/    |
        | de/feeds.html | de   | ../app/ |
        | fr/feeds.html | fr   | ../app/ |
        | it/feeds.html | it   | ../app/ |
        | es/feeds.html | es   | ../app/ |
