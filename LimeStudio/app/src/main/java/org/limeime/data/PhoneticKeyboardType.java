/*
 * Copyright 2026, The LimeIME Open Source Project
 */
package org.limeime.data;

/**
 * The type of 注音 (preference phonetic_keyboard_type) says how LIME reads the keys.
 *
 * <p>Only the four layouts with 注音 symbols stand for a type. Every other layout shows the same type
 * with other keys. The same rule as ManageImController.phoneticType on iOS.
 */
public final class PhoneticKeyboardType {

    private PhoneticKeyboardType() {
    }

    /** The type after the user picks a layout for 注音. */
    public static String withLayout(String present, String layout) {
        String own = ofLayout(layout);
        if (own != null) return own;
        // iOS always shows the own layout of the two symbol types. The English types read the keys in the same way.
        if ("eten26_symbol".equals(present)) return "eten26";
        if ("hsu_symbol".equals(present)) return "hsu";
        return present;
    }

    /**
     * The type for a stored pair that LIME until 6.1.38 could store: the keys show 倚天 or 許氏, but LIME
     * reads them in another way. Only the user or an own table leads to these three layouts, so they are right.
     * The layout of 標準 says nothing: until 6.1.38 each download of the 注音 table set it, whatever the type was.
     */
    public static String repaired(String present, String layout) {
        String own = ofLayout(layout);
        if (own == null || "standard".equals(own) || reading(own).equals(reading(present))) return present;
        return own;
    }

    private static String ofLayout(String layout) {
        if (layout == null) return null;
        switch (layout) {
            case "phonetic": return "standard";
            case "phoneticet41": return "eten";
            case "et26": return "eten26_symbol";
            case "hsu": return "hsu_symbol";
            default: return null;
        }
    }

    /** The table of the keys that LimeDB uses for a type, see LimeDB.getPhoneticImKeys. */
    private static String reading(String type) {
        if (type == null) return "standard";
        if (type.startsWith("eten26")) return "eten26";
        if (type.startsWith("hsu")) return "hsu";
        return type.equals("eten") ? "eten" : "standard";
    }
}
