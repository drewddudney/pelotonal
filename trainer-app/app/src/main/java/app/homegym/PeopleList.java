package app.homegym;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.text.Normalizer;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collection;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.regex.Pattern;

/** Who lives here and which picture belongs to whom, as the home server says it: /local/gym/people. Nothing of Android in here. */
final class PeopleList {
    static final long MINUTE=60000,HOUR=60*MINUTE;
    private static final int MOST=64;                      // more is not a household
    private static final Pattern COLOR=Pattern.compile("#[0-9A-Fa-f]{6}");

    static final class Person {
        final String uid,name,initials;
        final int color;
        /** Which picture, by its hash. "" = none, on purpose. null = nobody ever said: what is shown stays. */
        final String etag;
        Person(String uid,String name,String initials,int color,String etag){this.uid=uid;this.name=name;this.initials=initials;this.color=color;this.etag=etag;}
        boolean pictured(){return etag!=null && !etag.isEmpty();}
    }
    final String rev;
    final List<Person> all;
    private final String text;
    private PeopleList(String rev,List<Person> all) {
        this.rev=rev;this.all=all;
        StringBuilder b=new StringBuilder();
        for(Person p:all)b.append(p.uid).append('/').append(p.name).append('/').append(p.initials).append('/').append(p.color).append('/').append(p.etag).append('\n');
        text=b.toString();
    }

    /** null = not a list to go by. One odd person makes all of it odd: a half list would take pictures away from the others. */
    static PeopleList read(JSONObject from) {
        try {
            JSONArray rows=from.getJSONArray("people");
            if(from.optInt("version")!=1 || rows.length()>MOST)return null;
            List<Person> all=new ArrayList<>();
            Set<String> seen=new HashSet<>();
            for(int i=0;i<rows.length();i++) {
                JSONObject row=rows.getJSONObject(i);
                if(row.isNull("nativeUserId"))continue;        // somebody who only uses other machines
                String uid=row.getString("nativeUserId"),name=row.getString("name").trim(),color=row.getString("color"),etag=null;
                if(!Model.Roster.identifier(uid) || !seen.add(uid) || name.isEmpty() || !COLOR.matcher(color).matches())return null;
                if(!row.isNull("photo")) {
                    JSONObject photo=row.getJSONObject("photo");
                    if(!photo.has("etag"))return null;
                    etag=photo.isNull("etag")?"":photo.getString("etag");
                    if(!photo.isNull("etag") && !Household.DIGEST.matcher(etag).matches())return null;
                }
                String two=row.isNull("initials")?"":row.getString("initials").trim();
                all.add(new Person(uid,name,two.isEmpty() || two.length()>4?initials(name):two,0xff000000|Integer.parseInt(color.substring(1),16),etag));
            }
            return all.isEmpty()?null:new PeopleList(from.optString("rev"),all);
        } catch(JSONException odd){return null;}
    }
    /** In the words of the server, so that one reader is enough for its answer and for our own copy. */
    JSONObject write() throws JSONException {
        JSONArray rows=new JSONArray();
        for(Person p:all)rows.put(new JSONObject().put("nativeUserId",p.uid).put("name",p.name).put("initials",p.initials)
                .put("color",String.format(Locale.ROOT,"#%06X",p.color&0xffffff))
                .put("photo",p.etag==null?JSONObject.NULL:new JSONObject().put("etag",p.etag.isEmpty()?JSONObject.NULL:p.etag)));
        return new JSONObject().put("version",1).put("rev",rev).put("people",rows);
    }

    Person get(String uid) {
        for(Person p:all)if(p.uid.equals(uid))return p;
        return null;
    }
    /** The hashes of all pictures in it. */
    Set<String> pictures() {
        Set<String> out=new HashSet<>();
        for(Person p:all)if(p.pictured())out.add(p.etag);
        return out;
    }

    /** What can be shown after this answer. here: the pictures that are on this trainer. A new one that is not among them yet leaves the old
     *  one in its place, and so does a person without a word about a picture. Who is not on this list any more is gone. */
    PeopleList over(PeopleList before,Collection<String> here) {
        List<Person> now=new ArrayList<>();
        for(Person p:all) {
            Person old=before==null?null:before.get(p.uid);
            String kept=old==null || old.pictured() && !here.contains(old.etag)?null:old.etag;
            now.add(p.etag!=null && (p.etag.isEmpty() || here.contains(p.etag))?p:new Person(p.uid,p.name,p.initials,p.color,kept));
        }
        return new PeopleList(rev,now);
    }
    /** Whose picture has to be fetched. */
    List<Person> missing(Collection<String> here) {
        List<Person> out=new ArrayList<>();
        for(Person p:all)if(p.pictured() && !here.contains(p.etag))out.add(p);
        return out;
    }
    boolean same(PeopleList other){return other!=null && text.equals(other.text);}
    /** Somebody is called or coloured otherwise here than on the pages. Without a colour of his own nobody can differ. */
    boolean differs(List<Household.Member> shown) {
        for(Household.Member m:shown) {
            Person p=get(m.uid);
            if(p!=null && (!p.name.equals(m.name) || m.color!=0 && m.color!=p.color))return true;
        }
        return false;
    }

    /** How long until the next question. status: 0 = nobody answered. A server without pictures, with its service off or with an odd list is
     *  asked again after an hour; one that is away may be back in a minute. */
    static long pause(int status,boolean good){return good || status==0?MINUTE:HOUR;}

    /** A rename reaches the screen before the next household refresh. Use the letters for the name on screen. */
    static String initials(Person saved,String name) {
        return saved!=null && saved.name.equals(name)?saved.initials:initials(name);
    }
    /** The first letter of the first word, and of the last one when there are several, as the home server does it: brackets and other signs
     *  do not count. */
    static String initials(String name) {
        String[] all=Normalizer.normalize(name,Normalizer.Form.NFC).trim().split("\\s+");
        List<String> words=new ArrayList<>();
        for(String word:all)if(letter(word)>=0)words.add(word.substring(letter(word)));
        if(words.isEmpty())words=Arrays.asList(all);
        return first(words.get(0))+(words.size()>1?first(words.get(words.size()-1)):"");
    }
    /** Where the first letter or digit stands, -1 = there is none. */
    private static int letter(String word) {
        for(int i=0;i<word.length();i=word.offsetByCodePoints(i,1))if(Character.isLetterOrDigit(word.codePointAt(i)))return i;
        return -1;
    }
    private static String first(String word) {
        String large=word.isEmpty()?"":word.substring(0,word.offsetByCodePoints(0,1)).toUpperCase(Locale.US);
        return large.isEmpty()?"":large.substring(0,large.offsetByCodePoints(0,1));
    }

    static String hash(byte[] picture) {
        try {
            StringBuilder hex=new StringBuilder();
            for(byte b:MessageDigest.getInstance("SHA-256").digest(picture))hex.append(Integer.toHexString((b&255)+256).substring(1));
            return hex.toString();
        } catch(NoSuchAlgorithmException never){throw new IllegalStateException(never);}
    }
}
