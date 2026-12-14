<?php
/**
 * PHP coverage for tests/support/coverage.mjs: loaded as auto_prepend_file (PHP_INI_SCAN_DIR) in every PHP process the
 * tests start – unit tests, the API sandbox servers and the E2E servers. Needs pcov and NR_COVERAGE; does nothing
 * otherwise. Per process one file php-<pid>.json, merged under a lock: { "src/http.php": { "12": 1, "13": 0 } }.
 */
declare(strict_types=1);

if (extension_loaded('pcov') && is_string(getenv('NR_COVERAGE')) && getenv('NR_COVERAGE') !== '') {
    \pcov\start();
    register_shutdown_function(static function (): void {
        \pcov\stop();
        $now = [];
        foreach (\pcov\collect() as $file => $lines) {
            // INFO: sandboxes are copies in a temp dir – keep the path inside the repository
            if (!preg_match('~/((?:src|api)/[\w.-]+\.php)$~', $file, $m)) continue;
            foreach ($lines as $n => $count) $now[$m[1]][$n] = $count > 0 ? 1 : 0;
        }
        \pcov\clear();
        if ($now === []) return;
        $fh = fopen(getenv('NR_COVERAGE') . '/php-' . getmypid() . '.json', 'c+');
        if ($fh === false || !flock($fh, LOCK_EX)) return;
        $all = json_decode(stream_get_contents($fh) ?: '{}', true) ?: [];
        foreach ($now as $file => $lines) {
            foreach ($lines as $n => $hit) $all[$file][$n] = max($all[$file][$n] ?? 0, $hit);
        }
        ftruncate($fh, 0);
        rewind($fh);
        fwrite($fh, json_encode($all));
        flock($fh, LOCK_UN);
        fclose($fh);
    });
}
