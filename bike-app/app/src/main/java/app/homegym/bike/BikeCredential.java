package app.homegym.bike;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.util.Base64;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/** The bearer is encrypted with a device key and bound to the enrolled origin and household. */
final class BikeCredential {
    private static final String ALIAS = "homegym.bike.1";
    private static final String PROVIDER = "AndroidKeyStore";

    private static SecretKey key(boolean create) throws Exception {
        KeyStore store = KeyStore.getInstance(PROVIDER);
        store.load(null);
        if (store.containsAlias(ALIAS)) return (SecretKey)store.getKey(ALIAS, null);
        if (!create) throw new IllegalStateException("Pair this bike again");
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER);
        generator.init(new KeyGenParameterSpec.Builder(ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build());
        return generator.generateKey();
    }

    static String seal(String base, String home, String token) throws Exception {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, key(true));
        cipher.updateAAD((base + "\n" + home).getBytes(StandardCharsets.UTF_8));
        return Base64.getEncoder().encodeToString(cipher.getIV()) + "." +
                Base64.getEncoder().encodeToString(cipher.doFinal(token.getBytes(StandardCharsets.US_ASCII)));
    }

    static GymClient client(String base, String home, String sealed) throws Exception {
        String[] parts = sealed.split("\\.", -1);
        if (parts.length != 2) throw new IllegalArgumentException("Missing credential");
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, key(false), new GCMParameterSpec(128, Base64.getDecoder().decode(parts[0])));
        cipher.updateAAD((base + "\n" + home).getBytes(StandardCharsets.UTF_8));
        byte[] token = cipher.doFinal(Base64.getDecoder().decode(parts[1]));
        return new GymClient(base, new String(token, StandardCharsets.US_ASCII));
    }
}
