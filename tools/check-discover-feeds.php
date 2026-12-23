<?php
// INFO: checks every address in tools/discover-feeds.json against a running Collector – run before changing the list
//       and now and then (live network, so not part of npm test):
//         php -S 127.0.0.1:8080 -t . tests/support/router.php &   php tools/check-discover-feeds.php --api=http://127.0.0.1:8080/api/
//       A feed fails when the Collector cannot read it, finds no posts, or its newest post is older than --max-days.
//       The list holds 75 feeds, more than the Collector's 60 fetches per 10 minutes: on HTTP 429 the check waits
//       for Retry-After and asks again, so a full run can take about ten minutes.
//       Ads that end within 30 days are named first, so there is time to ask about an extension.
declare(strict_types=1);

if (PHP_SAPI !== 'cli') {
    http_response_code(404);
    exit;
}

$opts = getopt('', ['api::', 'max-days::']);
$api = rtrim((string)($opts['api'] ?? 'http://127.0.0.1:8080/api/'), '/') . '/';
$maxDays = (int)($opts['max-days'] ?? 14);
$list = json_decode((string)file_get_contents(dirname(__DIR__) . '/tools/discover-feeds.json'), true);
if (!is_array($list)) {
    fwrite(STDERR, "✗ tools/discover-feeds.json is not valid JSON\n");
    exit(1);
}

$soon = (new DateTimeImmutable('today +30 days'))->format('Y-m-d');
foreach ($list['feeds'] as $lang => $feeds) {
    foreach ($feeds as $f) {
        if (!empty($f['sponsored']) && (string)($f['until'] ?? '') <= $soon) printf("⏳ %s ad %s ends on %s\n", $lang, $f['name'], $f['until'] ?? '?');
    }
}

$failed = 0;
foreach ($list['feeds'] as $lang => $feeds) {
    foreach ($feeds as $f) {
        for ($try = 0; $try < 3; $try++) {
            $wait = 0;
            $ch = curl_init($api . 'collect?url=' . rawurlencode($f['url']));
            curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 60,
                CURLOPT_HEADERFUNCTION => function ($ch, string $h) use (&$wait): int {
                    if (preg_match('/^Retry-After:\s*(\d+)/i', $h, $m)) $wait = (int)$m[1];
                    return strlen($h);
                }]);
            $body = (string)curl_exec($ch);
            $status = curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
            if ($status !== 429) break;
            fwrite(STDERR, "… rate limit, waiting {$wait}s\n");
            sleep(min(max($wait, 1), 600));
        }
        $data = json_decode($body, true);
        $items = is_array($data['entries'] ?? null) ? $data['entries'] : [];
        $newest = 0;
        foreach ($items as $it) $newest = max($newest, (int)strtotime((string)($it['publishedAt'] ?? $it['updatedAt'] ?? '')));
        $age = $newest ? (time() - $newest) / 86400 : null;
        $problem = match (true) {
            $status !== 200 => "HTTP $status " . ($data['error']['code'] ?? $data['code'] ?? ''),
            !$items => 'no posts',
            $age === null => null,
            $age > $maxDays => sprintf('newest post %.0f days old', $age),
            default => null,
        };
        if ($problem) $failed++;
        printf("%s %s %-3s %-30s %3d posts%s %s\n", $problem ? '✗' : '✓', $lang, $f['cat'] === 'youtube' ? 'yt' : substr($f['cat'], 0, 3),
            $f['name'], count($items), $age === null ? '' : sprintf(', newest %.1f d', $age), $problem ? "– $problem" : '');
    }
}
echo $failed ? "\n✗ $failed feeds need a look\n" : "\n✓ all feeds deliver current posts\n";
exit($failed ? 1 : 0);
