package app.homegym.bike;

/** Generated ride IDs need neither JSON short escapes nor filename substitutions. */
final class RideId {
    private RideId(){}

    static boolean plain(String id){
        for(int i=0;i<id.length();i++){
            char c=id.charAt(i);
            if(c>='a' && c<='z' || c>='A' && c<='Z' || c>='0' && c<='9')continue;
            if(c!='.' && c!='_' && c!='-')return false;
        }
        return true;
    }

    /** Preserve the exact trace names used by existing saves, including legacy IDs. */
    static String fileStem(String id){
        if(id==null)return "";
        return plain(id)?id:id.replaceAll("[^A-Za-z0-9._-]","_");
    }
}
