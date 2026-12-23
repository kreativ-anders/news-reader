<?php
// INFO: renders the list of tools/discover-feeds.json into feeds.html; used by tools/build-i18n.php and the tests.
declare(strict_types=1);

// INFO: the curated feeds of one language, grouped by category: English lists global sources, every other language
//       the sources of its country (de = Germany, fr = France, it = Italy, es = Spain). No page mixes in another list.
//       Names and addresses come from tools/discover-feeds.json and are escaped; "Add" opens the app with ?add=<feed>,
//       which only fills in the follow form – nothing is followed without the user's click.
//       A channel often shares its name with the site (tagesschau), so YouTube links say so in their accessible name.
//       Paid entries ("sponsored": true) carry a visible label, also in the accessible name, stand last in their topic
//       and are capped at one per topic, so money never buys the top spot. Each runs for a booked time: "until" is its
//       last day, and from the day after the build leaves it out, so an expired ad never needs a hand edit, only a build.
function set_discover(string $html, array $list, string $lang, callable $t, ?DateTimeImmutable $today = null): string
{
    $re = '/(<!-- i18n:discover[^>]*-->\n)(.*?)([ \t]*<!-- \/i18n:discover -->)/s';
    if (!preg_match($re, $html)) return $html;
    $e = fn(string $s): string => htmlspecialchars($s, ENT_QUOTES, 'UTF-8');
    $plain = fn(string $key): string => $e(html_entity_decode(strip_tags((string)$t($key)), ENT_QUOTES | ENT_HTML5, 'UTF-8'));
    $ad = html_entity_decode(strip_tags((string)$t('discover.sponsored')), ENT_QUOTES | ENT_HTML5, 'UTF-8');
    $items = fn(array $feeds): string => implode('', array_map(fn($f) => '      <li>'
        . '<span class="fl-name">' . $e($f['name']) . '</span>' . (!empty($f['sponsored']) ? '<span class="fl-ad">' . $e($ad) . '</span>' : '')
        . '<span class="fl-site">' . $e($f['site']) . '</span>'
        . '<a class="btn btn-ghost" href="app/?add=' . $e(rawurlencode($f['url'])) . '" data-add="' . $e($f['cat']) . '" aria-label="'
        . $e(str_replace('{name}', $f['name'] . ($f['cat'] === 'youtube' ? ' (YouTube)' : '') . (!empty($f['sponsored']) ? " ($ad)" : ''), html_entity_decode(strip_tags((string)$t('discover.add_named')), ENT_QUOTES | ENT_HTML5, 'UTF-8'))) . '">'
        . $plain('discover.add') . "</a></li>\n", $feeds));
    $today = ($today ?? new DateTimeImmutable('today'))->format('Y-m-d');
    $groups = [];
    foreach ($list['categories'] as $cat) {
        $feeds = array_values(array_filter($list['feeds'][$lang] ?? [], fn($f) => $f['cat'] === $cat));
        $paid = array_values(array_filter($feeds, fn($f) => !empty($f['sponsored'])));
        foreach ($paid as $f) {
            $until = DateTimeImmutable::createFromFormat('!Y-m-d', (string)($f['until'] ?? ''));
            if (!$until || $until->format('Y-m-d') !== $f['until']) throw new RuntimeException("tools/discover-feeds.json: sponsored feed {$f['name']} needs \"until\" as YYYY-MM-DD");
        }
        $paid = array_values(array_filter($paid, fn($f) => $f['until'] >= $today));
        if (count($paid) > 1) throw new RuntimeException("tools/discover-feeds.json: $lang/$cat has more than one sponsored feed");
        $feeds = [...array_filter($feeds, fn($f) => empty($f['sponsored'])), ...$paid];
        if ($feeds) $groups["cat-$cat"] = [$plain("discover.cat_$cat"), "    <ul class=\"feedlist\">\n" . $items($feeds) . "    </ul>\n"];
    }
    $out = '  <nav class="jump" aria-label="' . $plain('discover.jump_label') . "\">\n    <ul>"
        . implode('', array_map(fn($id, $g) => "<li><a href=\"#$id\">{$g[0]}</a></li>", array_keys($groups), $groups)) . "</ul>\n  </nav>\n";
    foreach ($groups as $id => [$title, $body]) {
        $out .= "  <section class=\"cat\" aria-labelledby=\"$id\">\n    <h2 id=\"$id\">$title</h2>\n$body  </section>\n";
    }
    $date = DateTimeImmutable::createFromFormat('!Y-m-d', (string)$list['checked']);
    if (!$date) throw new RuntimeException('tools/discover-feeds.json: "checked" must be YYYY-MM-DD');
    $out .= '  <p class="checked">' . str_replace('{date}', '<time datetime="' . $date->format('Y-m-d') . '">' . $date->format((string)$t('discover.date_format')) . '</time>', $plain('discover.checked')) . "</p>\n";
    $out = preg_replace('/^(?=.)/m', '  ', $out);
    return preg_replace_callback($re, fn($m) => $m[1] . $out . $m[3], $html, 1);
}
