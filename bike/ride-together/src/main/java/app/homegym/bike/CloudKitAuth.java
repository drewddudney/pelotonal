package app.homegym.bike;

import java.nio.charset.StandardCharsets;
import java.security.*;
import java.security.spec.PKCS8EncodedKeySpec;
import java.text.SimpleDateFormat;
import java.util.*;

/**
 * CloudKit Web Services server-to-server request signing (ECDSA P-256 / SHA-256).
 * Signs "[ISO-8601 date]:[base64 SHA-256 of body]:[web service subpath]".
 */
final class CloudKitAuth {
    private CloudKitAuth(){}
    static String isoDate(long ms){
        SimpleDateFormat f=new SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'",Locale.US);f.setTimeZone(TimeZone.getTimeZone("UTC"));return f.format(new Date(ms));
    }
    static String stringToSign(String isoDate,byte[] body,String subpath) throws GeneralSecurityException {
        byte[] hash=MessageDigest.getInstance("SHA-256").digest(body);
        return isoDate+":"+Base64.getEncoder().encodeToString(hash)+":"+subpath;
    }
    static String sign(PrivateKey key,String isoDate,byte[] body,String subpath) throws GeneralSecurityException {
        Signature s=Signature.getInstance("SHA256withECDSA");s.initSign(key);
        s.update(stringToSign(isoDate,body,subpath).getBytes(StandardCharsets.UTF_8));
        return Base64.getEncoder().encodeToString(s.sign());
    }
    /** PKCS#8 "BEGIN PRIVATE KEY" PEM, as produced by `openssl pkcs8 -topk8 -nocrypt`. */
    static PrivateKey privateKey(String pem) throws GeneralSecurityException {
        String body=pem.replaceAll("-----(BEGIN|END) PRIVATE KEY-----","").replaceAll("\\s","");
        return KeyFactory.getInstance("EC").generatePrivate(new PKCS8EncodedKeySpec(Base64.getDecoder().decode(body)));
    }
    static String subpath(String container,String environment,String operation){
        return "/database/1/"+container+"/"+environment+"/public/records/"+operation;
    }
}
