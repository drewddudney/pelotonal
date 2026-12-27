package app.homegym.bike;

import android.os.Parcel;

/**
 * Reads one answer of the bike's own sensor service, field by field, in the order version 3002001 of that service writes them.
 * Anything out of place is refused rather than guessed, and any other version gives readings only, never a "ready" state.
 */
final class BikePacketReader {
    private BikePacketReader(){}
    static BikeHardware.Frame read(Parcel p,boolean knownVersion){
        if(p.dataSize()>131072)throw new IllegalArgumentException("Oversized bike response");
        p.readException();if(p.readInt()!=1)throw new IllegalArgumentException("No bike packet");
        long rpm=p.readLong(),power=p.readLong();p.readLong();p.readLong();int current=p.readInt(),target=p.readInt();
        if(!knownVersion)return new BikeHardware.Frame(rpm,power,current,target,null,-1,-1,-1,0,0,false,false,false);
        text(p,64);blob(p,4096);String time=text(p,48);p.readInt();p.readInt();
        int calibration=p.readInt(),encoder=p.readInt(),state=p.readInt();p.readInt();
        // The five code/time pairs are history. Current fault maps and operation state decide readiness.
        for(int i=0;i<5;i++){p.readInt();text(p,64);}
        int errors=errors(p,false);
        text(p,32768);p.readInt();for(int i=0;i<4;i++)text(p,256);p.readFloat();
        p.readInt();text(p,64);text(p,64);p.readInt();p.readInt();p.readInt();p.readFloat();p.readInt();p.readInt();p.readFloat();
        text(p,256);p.readInt();p.readInt();text(p,256);p.readInt();
        boolean nativeAuto=flag(p);p.readInt();p.readFloat();p.readInt();for(int i=0;i<4;i++)p.readInt();
        String nested=text(p,128);
        if(nested!=null){
            if(!nested.equals("com.onepeloton.affernetservice.V3BikeData"))throw new IllegalArgumentException("Unknown nested bike layout");
            p.readInt();for(int i=0;i<16;i++)p.readFloat();p.readInt();p.readByte();p.readInt();p.readFloat();
        }
        p.readInt();boolean immersiveAuto=flag(p);p.readInt();int health=p.readInt();errors+=errors(p,true);
        if(p.dataAvail()!=0)throw new IllegalArgumentException("Unknown trailing bike fields");
        // A newer kind of bike adds motor states this app has never seen. Show its readings, but never send it a command.
        BikeHardware.Frame frame=new BikeHardware.Frame(rpm,power,current,target,time,encoder,calibration,state,health,errors,nativeAuto,immersiveAuto,nested==null);
        if(!frame.validMetrics())throw new IllegalArgumentException("Invalid bike metrics");
        return frame;
    }
    private static boolean flag(Parcel p){int v=p.readInt();if(v!=0 && v!=1)throw new IllegalArgumentException("Invalid bike flag");return v==1;}
    private static String text(Parcel p,int max){String s=p.readString();if(s!=null && s.length()>max)throw new IllegalArgumentException("Oversized bike text");return s;}
    private static void blob(Parcel p,int max){int at=p.dataPosition(),n=p.readInt();if(n< -1 || n>max)throw new IllegalArgumentException("Invalid bike packet length");p.setDataPosition(at);p.createByteArray();}
    private static int errors(Parcel p,boolean optional){
        int n=p.readInt();if(optional && n==-1)return 0;if(n<1 || n>64)throw new IllegalArgumentException("Invalid fault map");
        int count=0;for(int i=0;i<n;i++){if(p.dataAvail()<4)throw new IllegalArgumentException("Truncated fault map");if(p.readInt()!=0)count++;}return count;
    }
}
