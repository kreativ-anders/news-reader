# Source: app/js/offline.js, app/js/reset.js, app/sw.js, app/js/app.js, app/js/db.js
# Implementation: app/js/offline.js
@app @offline
Feature: The app and the Later list work without a connection
  The service worker caches the app; posts moved to Later are saved as readable copies once.

  Scenario: The app opens offline
    Given the app was opened once
    When I open it without a connection
    Then it starts from the cached app files

  Scenario: Changes made offline are kept
    Given I am offline
    When I make decisions on posts
    Then the app stays usable
    And the changes are synced once the server is reachable again

  Scenario: Later posts are saved for offline reading
    When I move a post to Later
    Then a readable copy is fetched once from /api/article and stored on the device

  Scenario: A saved copy opens in the reader
    Given a post in Later has an offline copy
    When I open it
    Then it opens in a full-screen reader and the page behind it is inert
    And scrolling to the end offers to file the post under Done

  Scenario: Copies of finished posts are dropped
    Given a post with an offline copy is Done or Not interested
    Then its copy is removed after one day

  Scenario: A broken app cache never blocks the app
    Given the app cache on the device cannot be read or holds a forwarded copy of a page
    When I open the app
    Then it opens from the cache or the server instead of showing a browser error
    And forwarded answers are not stored in the app cache

  Scenario: A new version installs even when the app cache cannot be opened
    Given the browser cannot open the app cache on this device
    When a new version of the app is published
    Then it still takes over, so its fixes reach this device

  Scenario: Lost storage is explained instead of failing silently
    Given the app is open
    When the browser loses access to the app's storage
    Then I am told what happened and offered to reload
    And I learn that closing the browser completely helps when reloading does not

  Scenario: Damaged storage is reset from the error screen
    Given the browser can no longer open the storage of News on this device, while a fresh private window works
    When I start the app
    Then the error screen does not blame private windows but offers to reset News on this device
    When I confirm the reset
    Then the browser deletes the storage of News, including what it can no longer open itself
    And News starts again, empty, ready to pair again

  Scenario: The API never comes from the app cache
    Given the app is served from the root of its server
    When the app syncs or fetches a source
    Then the request goes to the server and its answer is not cached

  Scenario: A new version offers a reload
    Given a new version of the app was published
    When I start the app or return to it
    Then the new version takes over at once
    And the app offers "Reload" in a toast and in Settings
