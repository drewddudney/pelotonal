package app.homegym.bike;

/** Ride IDs the app makes need no escaping in JSON or in a file name. */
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

    /** The ride's trace file: its ID, with anything a file name can't hold replaced. */
    static String fileStem(String id){
        if(id==null)return "";
        return plain(id)?id:id.replaceAll("[^A-Za-z0-9._-]","_");
    }
}
