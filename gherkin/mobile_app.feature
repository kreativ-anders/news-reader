# Source: flutter/lib/main.dart, flutter/lib/ui/home.dart, flutter/lib/ui/mark.dart, flutter/lib/core/reader.dart, flutter/lib/core/records.dart, flutter/lib/core/store.dart, flutter/lib/core/collector.dart, flutter/lib/core/feed_id.dart, flutter/lib/core/opml.dart, flutter/lib/core/sync.dart, flutter/lib/core/sync_rules.dart, flutter/lib/core/vault.dart, flutter/lib/i18n.dart
# Implementation: flutter/lib/core/reader.dart
@native @flow
Feature: The native app (iOS and Android) follows the same rules as the web app
  The Flutter app in flutter/ is a first, slim version of the native app (issue #3). It keeps the rules of the
  web app: reading data stays on the device, posts arrive newest first and move only by the user's decision.
  Records have the web app's shape and the sync core speaks the web app's format. Not in this version yet:
  pairing in the screens, removing other devices, OPML export, folders, offline copies, share sheet, background refresh.

  Scenario: First run invites to follow a website
    Given I follow no feed yet
    When I open the app
    Then the Inbox says my front page is empty
    And "Add your first feed" opens Feeds

  Scenario: The app has the web app's layout
    When I open the app
    Then the top bar shows the web app's logo and "News", Search, the sync status, Refresh and Settings, like the web app
    And the logo's headline bar is black in light and white in dark appearance, and the home screen icon is the web app's icon
    And the bottom bar shows Sources, Inbox, Later, Done and Feeds in this order, Inbox and Later with their counts
    And up to 420 points wide the sync status is an icon with its text as tooltip, like on a narrow browser window
    And Settings opens from the top bar, and no button of the bottom bar is marked there

  Scenario: Sources filter a view by folder or feed, like the drawer on the web
    When I choose Sources
    Then a drawer lists All feeds, the folders with their feeds, then the feeds without folder, each with its count in the current view
    And outside Inbox, Later and Done it filters the Inbox
    When I pick a folder or feed
    Then the list shows only its posts, a chip names the filter, and removing the chip shows all feeds again

  Scenario: Search goes to views, folders, feeds and posts, like the web's palette
    When I choose Search and type
    Then views, folders, feeds and posts appear whose words all match, regardless of case and accents
    And posts whose title matches come first, then newest first, at most 40, each naming its feed and where it lives
    And picking a view or a post opens that view, a folder or feed filters the Inbox, and a post under Not interested opens in the browser

  Scenario: Following a website fills the Inbox like on the web
    When I follow "example.com/feed" in Feeds
    Then the app asks the Collector of my server, never the source directly
    And the feed gets the same feed id as in the web app
    And the Inbox shows its posts of the last 14 days, at least the newest 3, newest first
    And a feed I already follow is refused, and server errors get the web app's friendly texts

  Scenario: Feeds come over from another reader by OPML, like on the web
    When I choose "Import OPML" in Feeds and pick an OPML file
    Then every outline with a feed address is followed, with the title from the file and the folder of its enclosing outline
    And feeds I already follow, or that appear twice, are skipped, four feeds are asked at a time and the progress is shown
    And a feed whose server is busy or unreachable is still added – the next refresh fills it
    And the result says how many were imported and names every feed that failed with its reason
    And a file that is not OPML, or larger than 2 MB, is refused with "That’s not an OPML file."

  Scenario: Posts move only by my decision, and every move can be undone
    When I choose Read now, Later or Not interested on a post in the Inbox
    Then Read now opens the original in the browser and files the post under Done, like tapping its headline
    And Later and Not interested move it to Later or Done › Not interested
    And a toast offers to undo for a few seconds
    And swiping right (Later) or left (Not interested) is only a shortcut: every action is also a button

  Scenario: Later and Done stay complete
    Given I saved a post for later
    When its feed no longer lists it, or I unfollow the feed
    Then Later still shows its title and link, from the snapshot in its record

  Scenario: Opening the app checks for new posts
    When I open the app or bring it back after 15 minutes
    Then all followed feeds are checked, three at a time
    And pulling down the Inbox or the refresh button checks them at once
    And a feed that fails keeps its posts and shows the reason in Feeds

  Scenario: Everything stays on the device
    When I close and reopen the app
    Then feeds, decisions, language, appearance and server are still there, from one file in the app's own storage
    And a damaged file is kept aside instead of being overwritten

  Scenario: Settings mirror the web app
    When I open Settings
    Then I can pick the language (English, Deutsch, Français, Italiano, Español) and the appearance
    And I can enter my own server, which must be a web address
    And privacy, imprint and kreativ-anders open in the browser

  Scenario: A mobile release raises version and build number
    When the "Mobile release" workflow runs with patch, minor or major
    Then flutter/pubspec.yaml and the version in Settings get the next version, and the build number rises by one
    And the release commit is tagged mobile-vX.Y.Z and reaches main through a pull request
    And the tag's signed builds go to TestFlight and Google Play internal testing, via fastlane

  Scenario: Store credentials stay with the store uploads
    Given the store secrets live in the GitHub environment "app-stores"
    Then only the "Mobile store" workflow on a mobile-vX.Y.Z tag reads them, never a branch or a pull request
    And the Android upload key and the iOS certificates never land in the repository
    And CI only reads the iOS certificates, it never creates or revokes them
    And a platform whose secrets are missing is skipped with a notice
    And fastlane sends no usage data

  Scenario: The app and the web app read and write the same sync data
    Given the sync core of the app (not yet reachable from its screens – pairing follows)
    Then it seals and opens sync data byte for byte like the web app: the same key derivation, gzip and AES-GCM
    And a phone with the app and a browser with the web app open each other's sync data and forwards, proven in CI by pinned vectors in tests/fixtures/sync/vectors.json from both sides
    And a sync round works like the web app's: fetch, merge by newest change, upload only what is newer, start over on a conflict
    And it follows a forward to a new key, goes back to local only when another device removed it, and shrinks sync data over the server limit
    And record checks, pruning, slimming, unsorted posts that travel along and inactive devices run from the same executable features as the web app

  Scenario: The app speaks the web app's texts
    Then every text comes from app/i18n/*.json, copied to flutter/assets/i18n/ by tool/copy_i18n.dart
    And plurals and placeholders follow app/js/i18n.js
    And views appear in the web app's order: Sources, Inbox, Later, Done, Feeds, with Settings in the top bar
