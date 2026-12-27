package app.homegym;

import android.annotation.SuppressLint;
import android.widget.FrameLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;

/** Full-stage settings page for a standard Bluetooth heart-rate strap (0x180D), matching HeadsetPage. */
@SuppressLint({"ViewConstructor","SetTextI18n"})
final class HeartPage extends FrameLayout {
    private static final int ROW=96;
    private static final class FoundStrap {
        final String address,name;
        FoundStrap(String address,String name){this.address=address;this.name=name;}
    }

    private final GymScreen a;
    private final HeartStraps straps;
    private final String memberId,memberName;
    private final FrameLayout front,list;
    private final List<FoundStrap> found=new ArrayList<>();
    private final Runnable onUpdate=this::refresh;
    private Runnable stopScan;
    private boolean scanning;
    private String problem="";
    private String drawn="",listed="";

    HeartPage(GymScreen a,String memberId,String memberName,Runnable close) {
        super(a);
        this.a=a;
        this.straps=HeartStraps.get(a);
        this.memberId=memberId==null?"":memberId.trim();
        this.memberName=memberName==null?"":memberName.trim();
        setBackgroundColor(Look.GROUND);
        LiftSheet.shield(this);
        Rows.head(a,this,"Heart rate strap","Back",1040,close);
        front=GymScreen.place(this,new FrameLayout(a),0,184,1080,300);
        ScrollView scroll=GymScreen.place(this,new ScrollView(a),0,496,1080,1424);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.setOverScrollMode(OVER_SCROLL_NEVER);
        list=new FrameLayout(a);
        scroll.addView(list,1080,-2);
    }

    @Override protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        straps.open();
        straps.watch(onUpdate);
        refresh();
    }

    /** Also when the screen goes to sleep on this page. */
    @Override protected void onWindowVisibilityChanged(int visibility) {
        super.onWindowVisibilityChanged(visibility);
        straps.look(visibility==VISIBLE?memberId:"");
    }

    @Override protected void onDetachedFromWindow() {
        stopScan();
        straps.unwatch(onUpdate);
        straps.look("");
        super.onDetachedFromWindow();
    }

    private void startScan() {
        if(scanning || memberId.isEmpty())return;
        found.clear();
        problem="";
        scanning=true;
        refresh();
        stopScan=HeartMonitor.find(a,new HeartMonitor.Found() {
            @Override public void found(String address,String name) {
                if(!scanning)return;
                for(FoundStrap s:found)if(s.address.equals(address))return;
                found.add(new FoundStrap(address,name));
                refresh();
            }
            @Override public void finished(String why) {
                scanning=false;
                stopScan=null;
                problem=why==null?"":why;
                refresh();
            }
        });
    }

    private void stopScan() {
        Runnable stop=stopScan;
        stopScan=null;
        scanning=false;
        if(stop!=null)stop.run();
    }

    private void pick(FoundStrap strap) {
        stopScan();
        problem="";
        straps.remember(memberId,strap.address,strap.name);
        refresh();
    }

    private void refresh() {
        HeartStraps.Status s=straps.status(memberId);
        String frontKey=memberId+"|"+memberName+"|"+scanning+"|"+problem+"|"+s.address+"|"+s.name+"|"+s.status+"|"+s.bpm+"|"+s.connected;
        if(!frontKey.equals(drawn)) {
            drawn=frontKey;
            front.removeAllViews();
            drawFront(s);
        }
        StringBuilder listKey=new StringBuilder();
        listKey.append(memberId).append('|').append(scanning).append('|').append(s.address).append('|').append(found.size());
        for(FoundStrap f:found)listKey.append('|').append(f.address).append('=').append(f.name);
        String lk=listKey.toString();
        if(!lk.equals(listed)) {
            listed=lk;
            list.removeAllViews();
            drawList(s);
        }
    }

    private void drawFront(HeartStraps.Status s) {
        if(memberId.isEmpty()) {
            say("Choose who’s lifting first","Pick a profile on the start page so this trainer knows whose heart rate strap to remember.",Look.LABEL);
            return;
        }
        if(scanning) {
            say("Looking for straps…","Wear the strap (wet the pads) and hold it near the trainer. This takes 12 seconds.",Look.LABEL);
            Look.button(a,front,"Stop",Look.SIDE,172,240,76,Look.FILL,()->{stopScan();refresh();})
                .setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX,26);
            return;
        }
        boolean paired=s.paired(),on=s.connected;
        FrameLayout disc=Look.box(front,Look.SIDE,8,96,96,on?Look.LABEL:Look.FILL,48);
        GymScreen.place(disc,new DrawerIcon(a,DrawerIcon.Kind.HEART,46,on?Look.GROUND:Look.LABEL),0,0,96,96);
        int w=paired?660:880;
        String title=paired?s.name:"No strap paired";
        Look.fit(Look.words(front,title,160,12,w,50,38,Look.title(a),Look.LABEL),w,38,.7f);
        String detail=statusLine(s);
        Look.words(front,detail,160,64,w,36,25,Look.medium(a),s.bpm>0?Look.LABEL:Look.SECOND);
        if(paired)Look.button(a,front,"Forget",850,24,190,64,Look.FILL,()->{problem="";straps.forget(memberId);refresh();});
        if(!problem.isEmpty())Look.lines(front,problem,Look.SIDE,142,Look.WIDE,4,25,Look.medium(a),Look.WARN);
    }

    private String statusLine(HeartStraps.Status s) {
        String who=memberName.isEmpty()?"":memberName+" · ";
        if(!s.paired())return who+"No Bluetooth heart rate strap remembered";
        if(s.bpm>0)return who+s.bpm+" bpm · Connected";
        if(!s.status.isEmpty())return who+s.status;
        return who+"Remembered strap";
    }

    private void say(String title,String text,int ink) {
        Look.fit(Look.words(front,title,Look.SIDE,10,Look.WIDE,56,38,Look.title(a),ink),Look.WIDE,38,.7f);
        Look.lines(front,text,Look.SIDE,78,Look.WIDE,3,26,Look.regular(a),Look.SECOND);
    }

    private void drawList(HeartStraps.Status current) {
        Look.heading(a,list,"Nearby straps",2,null);
        boolean mayScan=!scanning && !memberId.isEmpty();
        TextView find=Look.button(a,list,"Look for straps",740,0,300,56,Look.FILL,mayScan?this::startScan:()->{});
        find.setAlpha(mayScan?1:.35f);
        find.setClickable(mayScan);
        int y=80;
        if(found.isEmpty()) {
            String empty=scanning?"Searching nearby Bluetooth heart rate straps…":"Tap Look for straps while wearing your strap";
            Look.words(list,empty,Look.SIDE,y,Look.WIDE,72,25,Look.regular(a),Look.SECOND);
            y+=88;
        } else {
            FrameLayout group=Rows.group(list,y,ROW*found.size());
            int i=0;
            for(FoundStrap f:found) {
                boolean mine=current.paired() && current.address.equals(f.address);
                String value=mine?"Selected":f.address;
                FrameLayout r=Rows.row(a,group,i++,ROW,112,f.name,value,f.name,()->pick(f));
                GymScreen.place(r,new DrawerIcon(a,DrawerIcon.Kind.HEART,40,mine?a.accent():Look.LABEL),32,0,56,ROW);
            }
            y+=ROW*found.size()+20;
        }
        y=Rows.foot(a,list,"Standard Bluetooth heart rate straps (Polar, Garmin, Wahoo, Coospo) work instead of an Apple Watch or beside one. Each person keeps their own. It links while this page is open and during your workout, and rests while your watch measures.",y,4);
        Look.space(list,y,60);
    }
}
