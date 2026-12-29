package app.homegym.bike;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.InvalidKeyException;
import java.security.KeyStore;
import java.security.UnrecoverableKeyException;
import java.util.Base64;
import javax.crypto.AEADBadTagException;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/**
 * The token of the home's own server as this bike saves it: encrypted with a key that never leaves the bike, and of use only for
 * the address and the home it was given for.
 */
final class HomeToken {
    /** The key's name, and the one of apps from before My Gym. */
    static final String ALIAS = "homeserver.bike.1", OLD = "homegym.bike.1";
    private static final String PROVIDER = "AndroidKeyStore", CIPHER = "AES/GCM/NoPadding";

    private HomeToken() {}

    /** What's saved can't be opened: Android gave the key away, or it was made with another one. Only a new code helps. */
    static final class Lost extends GeneralSecurityException {
        Lost(Throwable cause) { super("This bike lost its key", cause); }
    }

    static String seal(String base, String home, String token) throws Exception {
        Cipher cipher = Cipher.getInstance(CIPHER);
        cipher.init(Cipher.ENCRYPT_MODE, key(ALIAS, true));
        cipher.updateAAD(place(base, home));
        byte[] sealed = cipher.doFinal(token.getBytes(StandardCharsets.US_ASCII));
        return Base64.getEncoder().encodeToString(cipher.getIV()) + "." + Base64.getEncoder().encodeToString(sealed);
    }

    static String open(String base, String home, String saved) throws Exception { return open(ALIAS, base, home, saved); }
    static String open(String alias, String base, String home, String saved) throws Exception {
        String[] parts = saved.split("\\.", -1);
        if (parts.length != 2) throw new Lost(null);
        Cipher cipher = Cipher.getInstance(CIPHER);
        try {
            cipher.init(Cipher.DECRYPT_MODE, key(alias, false), new GCMParameterSpec(128, Base64.getDecoder().decode(parts[0])));
            cipher.updateAAD(place(base, home));
            return new String(cipher.doFinal(Base64.getDecoder().decode(parts[1])), StandardCharsets.US_ASCII);
        } catch (AEADBadTagException | InvalidKeyException | UnrecoverableKeyException other) { throw new Lost(other); }
    }

    private static byte[] place(String base, String home) { return (base + "\n" + home).getBytes(StandardCharsets.UTF_8); }

    private static SecretKey key(String alias, boolean create) throws Exception {
        KeyStore store = KeyStore.getInstance(PROVIDER);
        store.load(null);
        if (store.containsAlias(alias)) return (SecretKey)store.getKey(alias, null);
        if (!create) throw new Lost(null);
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER);
        generator.init(new KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build());
        return generator.generateKey();
    }
}
