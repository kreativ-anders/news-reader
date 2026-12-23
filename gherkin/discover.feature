# Source: feeds.html, tools/discover-feeds.json, tools/build-i18n.php, tools/discover-render.php, tools/check-discover-feeds.php, site.js, track.js, index.html, app/js/app.js, i18n/en.json, app/i18n/en.json
# Implementation: tools/discover-render.php
@site
Feature: Discover feeds – a short list of well-known sources to start with
  RSS feels technical to many people. feeds.html lists a few well-known sources per language and topic, and
  "Add" opens the app with the feed filled in. English lists global sources, the other languages the sources of
  their country: German for Germany, French for France, Italian for Italy, Spanish for Spain. The list is curated by hand in tools/discover-feeds.json, sorted
  by topic and never by popularity. A site's own place on the list is a paid ad, always marked and limited in time.

  Scenario: Well-known sources grouped by topic, for my country
    Given the page "Discover feeds" at /feeds.html, /de/feeds.html, /fr/feeds.html, /it/feeds.html or /es/feeds.html
    Then it lists three sources each under News, Politics, Sport, Tech and YouTube
    And they are global sources on the English page and sources from the page's country on the others
    And no page mixes in the list of another language
    And the page says whose sources it lists and that the English page has the global ones
    And links at the top jump to each topic
    And the page says when every address was last checked and that paid entries are marked

  Scenario: Paid entries are marked and never on top
    Given a site paid for its place on the list
    Then its entry carries the label "Ad" in the page language, also in the name of its Add button
    And it stands last in its topic
    And each topic holds at most one paid entry

  Scenario: Paid entries run for the booked time
    Given a site booked its place until a given day
    Then its entry is listed up to and including that day
    And the next build leaves it out
    And the tests fail as soon as an entry has run out, until it is removed
    And tools/check-discover-feeds.php names every ad that ends within 30 days

  Scenario: The main navigation stays in place
    Given the page "Discover feeds"
    Then the top bar shows the same links as the start page: Reader, Discover feeds, Sync, Collector, Self-host, FAQ and Open News
    And "Discover feeds" is marked as the current page
    And the other links lead to their section on the start page in the page language

  Scenario: Add opens the app with the feed filled in
    When I choose "Add" next to a source
    Then the app opens in the page language on Feeds with that feed address in the follow form
    And nothing is followed until I tap Follow
    And a feed I already follow is never added twice – the app says so as soon as it opens
    And YouTube sources point to the channel's video feed, not to the channel page

  Scenario: The list only holds addresses that work
    Given tools/check-discover-feeds.php runs every address through the Collector
    Then each one answers with posts, and the newest is at most 14 days old
    And a feed that fails is replaced or removed before the list changes

  Scenario: Help for sites that are not on the list
    Then the page explains that the normal address of a site is enough
    And that the address of a YouTube channel works too
    And where to look for a feed by hand

  Scenario: Bookmark button for any website
    Then the page offers the "+ News" bookmark with one sentence on how to use it
    And it says to show the bookmarks bar from the browser menu, with the common shortcut only as a hint
    And the bookmark opens the app of the server that delivered the page
    And clicking it on the page does nothing – it is meant to be dragged
    When I choose "Copy the bookmark"
    Then the bookmark address is on my clipboard and the page says what to do with it
    And on a phone the page points to the Share menu of the installed app instead

  Scenario: Asking about a paid ad
    Then the page says that a site's own place on the list is a paid ad, how it is marked and that it runs for a booked time
    When I choose "Ask about an ad"
    Then my e-mail program opens a message to the News Reader address with a subject in the page language
    And the message lists, in the page language, what to fill in: site, feed address, list, topic, start, duration and a price proposal
    And it offers a link to news-reader.app as an alternative to money
    And the address does not appear as plain text in the page source
    And without JavaScript the button leads to the imprint, which has the contact details

  Scenario: The site and the app lead to the list
    Then the start page links to "Discover feeds" in the navigation, the reader section, the FAQ and the footer
    And the app links to it on the first-run screen and above the follow form in Feeds, in the app language

  Scenario: Counting stays anonymous
    Then "Add" counts an event with the topic only, never which feed
    And copying or dragging the bookmark counts an event with the way only
