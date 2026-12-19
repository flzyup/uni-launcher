package xyz.i4o.uni.launcher.core;

import java.util.Locale;

/**
 * Pure metadata helpers for built-in car OEM multimedia containers (e.g. {@code com.tencent.wecarflow}).
 *
 * <p>On LinkCo/Geely IP753 firmware, {@code com.tencent.wecarflow} writes the rotating current
 * lyric line into {@code METADATA_KEY_TITLE} and the true song title into
 * {@code METADATA_KEY_DISPLAY_TITLE}. Reading {@code TITLE} directly breaks track identity,
 * cover caching, and catalogue lyric resolution.
 */
public final class OemMediaMetadata {
    private OemMediaMetadata() {}

    /**
     * Resolves the real song title for a session. For OEM multimedia containers, prefers
     * {@code displayTitle} over {@code rawTitle}; for normal players, prefers {@code rawTitle}.
     */
    public static String resolveTitle(String pkg, String rawTitle, String displayTitle) {
        String raw = trim(rawTitle);
        String display = trim(displayTitle);
        if (MediaSourcePolicy.isOemMultimediaPackage(pkg)) {
            return !display.isEmpty() ? display : raw;
        }
        return !raw.isEmpty() ? raw : display;
    }

    /**
     * Extracts the live single-line lyric published in {@code METADATA_KEY_TITLE} by an OEM
     * multimedia container, or empty when {@code rawTitle} is missing or equals {@code displayTitle}.
     */
    public static String resolveInlineLyric(String pkg, String rawTitle, String displayTitle) {
        if (!MediaSourcePolicy.isOemMultimediaPackage(pkg)) return "";
        String raw = trim(rawTitle);
        String display = trim(displayTitle);
        if (raw.isEmpty() || display.isEmpty() || raw.equals(display)) return "";
        return raw;
    }

    /**
     * True when two track descriptions refer to the same recording (used to guard borrowing
     * artwork/lyrics from {@code OfficialMediaBridge.OemPlayback}).
     */
    public static boolean sameTrack(String titleA, String artistA, String titleB, String artistB) {
        String normTitleA = normalize(titleA);
        String normTitleB = normalize(titleB);
        if (normTitleA.isEmpty() || normTitleB.isEmpty()) return false;
        if (!normTitleA.equals(normTitleB)) return false;
        String normArtistA = normalize(artistA);
        String normArtistB = normalize(artistB);
        if (normArtistA.isEmpty() || normArtistB.isEmpty()) return true;
        return normArtistA.equals(normArtistB)
                || normArtistA.contains(normArtistB)
                || normArtistB.contains(normArtistA);
    }

    private static String trim(String value) {
        return value == null ? "" : value.trim();
    }

    private static String normalize(String value) {
        return value == null ? "" : value.trim().toLowerCase(Locale.ROOT);
    }
}
