# Source: tools/discover-feeds.json, tools/build-i18n.php, feeds.html
# Implementation: tools/build-i18n.php
# Executable: tests/js/discover-list.bdd.test.mjs
@executable @site
Feature: The curated feed list follows a few simple rules
  tools/discover-feeds.json is the only source of the list on feeds.html. These rules keep it complete and make
  sure every language page offers exactly its feeds, each linked to the app with its address encoded.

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

    Scenario Outline: Every language has something for each start
      Given the curated feed list
      Then "<lang>" has at least <n> feeds, among them news, sport and YouTube

      Examples:
        | lang | n  |
        | en   | 10 |
        | de   | 10 |
        | fr   | 6  |
        | it   | 6  |
        | es   | 6  |

  Rule: Each page offers exactly its list

    Scenario Outline: Add links lead into the app
      Given the page "<page>"
      Then every "<lang>" feed has an Add link to "<app>?add=" with its address encoded
      And it <english> an English section with every English feed
      And it has no other Add links
      And every Add link has a name of its own

      Examples:
        | page          | lang | app     | english  |
        | feeds.html    | en   | app/    | has no   |
        | de/feeds.html | de   | ../app/ | has      |
        | fr/feeds.html | fr   | ../app/ | has      |
        | it/feeds.html | it   | ../app/ | has      |
        | es/feeds.html | es   | ../app/ | has      |
