package app.homegym.bike;

import android.content.Context;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;

/**
 * What a build knows about a home of its own before any server says so: one private file, src/private/assets/household.json, that is
 * never published (household.example.json has its form). It only fills in what the home's server doesn't send. Without the file the
 * app is a clean new install for anybody.
 */
final class HomeSeed {
    static final HomeSeed NONE=new HomeSeed("","","",Collections.emptyList(),Race.OFF);

    static final class Rider {
        /** The key this person's saved rides have on this bike and in the home's iCloud. */
        final String id,name,fund;
        final int tint,slot,maxResistance;
        Rider(String id,String name,int tint,int slot,int maxResistance,String fund){
            this.id=id;this.name=name;this.tint=tint;this.slot=slot;this.maxResistance=maxResistance;this.fund=fund;
        }
        RiderProfiles.Profile profile(){return new RiderProfiles.Profile(id,name,0,slot,false).tinted(tint);}
    }
    final String timeZone,address,certificate;
    final List<Rider> riders;
    final Race race;
    private HomeSeed(String timeZone,String address,String certificate,List<Rider> riders,Race race){
        this.timeZone=timeZone;this.address=address;this.certificate=certificate;this.riders=Collections.unmodifiableList(riders);this.race=race;
    }

    /** The build's own seed, or {@link #NONE}. */
    static HomeSeed load(Context app){
        try(InputStream in=app.getAssets().open("household.json")){
            ByteArrayOutputStream all=new ByteArrayOutputStream();byte[] part=new byte[4096];for(int n;(n=in.read(part))>0;)all.write(part,0,n);
            return parse(all.toString(StandardCharsets.UTF_8.name()));
        }catch(FileNotFoundException none){return NONE;}
        catch(IOException | RuntimeException wrong){android.util.Log.w("RideProfiles","The home's seed can't be read.");return NONE;}
    }
    static HomeSeed parse(String text){
        Map<?,?> all=(Map<?,?>)Json.parse(text);List<Rider> riders=new ArrayList<>();List<String> ids=new ArrayList<>();
        for(Object item:all.get("riders") instanceof List?(List<?>)all.get("riders"):Collections.emptyList()){
            Map<?,?> row=(Map<?,?>)item;String id=(String)row.get("id");int color=RiderProfiles.parse((String)row.get("color"));
            riders.add(new Rider(id,row.get("name") instanceof String?(String)row.get("name"):id,color==0?RiderProfiles.COLORS[riders.size()%RiderProfiles.COLOR_COUNT]:color,
                whole(row,"slot",RiderProfiles.NO_SLOT),whole(row,"maxResistance",0),row.get("fund") instanceof String?(String)row.get("fund"):""));
            ids.add(id);
        }
        Map<?,?> server=all.get("server") instanceof Map?(Map<?,?>)all.get("server"):Collections.emptyMap();
        Race race=Race.read(all.get("race"),id->ids.contains(id)?id:null,true);
        return new HomeSeed(text(all,"timeZone"),text(server,"address"),text(server,"certificate"),riders,
            race.rules.isEmpty()?Race.OFF:new Race(race.rules,race.riders.isEmpty()?ids:race.riders,race.challengesFrom,true));
    }
    private static String text(Map<?,?> from,String key){return from.get(key) instanceof String?(String)from.get(key):"";}
    private static int whole(Map<?,?> from,String key,int without){return from.get(key) instanceof Long?Math.toIntExact((Long)from.get(key)):without;}

    List<String> ids(){List<String> ids=new ArrayList<>();for(Rider rider:riders)ids.add(rider.id);return ids;}
    /** The riders as a bike that was theirs before it had profiles gets them. */
    RiderProfiles profiles(){List<RiderProfiles.Profile> all=new ArrayList<>();for(Rider rider:riders)all.add(rider.profile());return new RiderProfiles(all);}
}
