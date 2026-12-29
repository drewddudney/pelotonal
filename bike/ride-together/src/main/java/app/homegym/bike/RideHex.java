package app.homegym.bike;

/** Lowercase hex for fixed-size catalog and thumbnail digests, with no Formatter per byte. */
final class RideHex {
    private static final String DIGITS = "0123456789abcdef";

    private RideHex() {}

    static String prefix(byte[] data, int count) {
        char[] text = new char[count * 2];
        for (int i = 0; i < count; i++) {
            int value = data[i] & 0xff;
            text[i * 2] = DIGITS.charAt(value >>> 4);
            text[i * 2 + 1] = DIGITS.charAt(value & 15);
        }
        return new String(text);
    }
}
