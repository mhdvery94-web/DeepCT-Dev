<?php

namespace App\Support;

/**
 * Turns a message this platform wrote into the reader's language.
 *
 * The sentences live where they are raised, in one language. `lang/id.json`
 * and `lang/en.json` hold the other one, keyed by the original sentence with
 * `:placeholders` for the parts that vary. Translating on the way out, rather
 * than where the sentence is raised, also covers text that was stored hours
 * ago by a queue job that had no reader to ask — a failed prediction's
 * `error_message`, a notification.
 *
 * Anything that is not a known sentence comes back unchanged.
 */
final class ApiMessages
{
    public const LOCALES = ['id', 'en'];

    /** @var array<string, array{exact: array<string, string>, patterns: array<string, string>}> */
    private static array $compiled = [];

    public static function translate(?string $text, ?string $locale = null): ?string
    {
        $locale ??= app()->getLocale();
        $clean = trim((string) $text);

        if ($clean === '' || ! in_array($locale, self::LOCALES, true)) {
            return $text;
        }

        $lines = self::compiled($locale);

        if (isset($lines['exact'][$clean])) {
            return $lines['exact'][$clean];
        }

        foreach ($lines['patterns'] as $pattern => $translation) {
            if (preg_match($pattern, $clean, $found) !== 1) {
                continue;
            }

            $values = [];
            foreach ($found as $name => $value) {
                if (is_string($name)) {
                    // `:reason` and `:detail` often carry another known sentence.
                    $values[":{$name}"] = self::translate($value, $locale);
                }
            }

            return strtr($translation, $values);
        }

        return $text;
    }

    /** @return array{exact: array<string, string>, patterns: array<string, string>} */
    private static function compiled(string $locale): array
    {
        if (isset(self::$compiled[$locale])) {
            return self::$compiled[$locale];
        }

        $exact = [];
        $templates = [];
        $file = lang_path("{$locale}.json");
        $lines = is_file($file) ? json_decode((string) file_get_contents($file), true) : [];

        foreach (is_array($lines) ? $lines : [] as $source => $translation) {
            preg_match('/:[a-z_]+/', $source) === 1
                ? $templates[$source] = $translation
                : $exact[$source] = $translation;
        }

        // The most specific template first, so a catch-all such as
        // ":name must be a 16-bit grayscale TIFF." never wins over a longer one.
        uksort($templates, fn (string $a, string $b) => self::literalLength($b) <=> self::literalLength($a));

        $patterns = [];
        foreach ($templates as $source => $translation) {
            $seen = [];
            $regex = preg_replace_callback(
                '/\\\\:([a-z_]+)/',
                function (array $m) use (&$seen): string {
                    if (isset($seen[$m[1]])) {
                        return "\\k<{$m[1]}>";
                    }
                    $seen[$m[1]] = true;

                    return "(?<{$m[1]}>.+?)";
                },
                preg_quote($source, '/')
            );
            $patterns["/^{$regex}$/su"] = $translation;
        }

        return self::$compiled[$locale] = ['exact' => $exact, 'patterns' => $patterns];
    }

    private static function literalLength(string $template): int
    {
        return strlen((string) preg_replace('/:[a-z_]+/', '', $template));
    }
}
