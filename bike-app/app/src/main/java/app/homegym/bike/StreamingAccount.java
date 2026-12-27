package app.homegym.bike;

import android.content.Context;
import android.widget.EditText;
import static app.homegym.bike.Ui.*;

/** Streaming sign-ins belong to the tablet, independently of its selected workout rider. */
final class StreamingAccount {
    private StreamingAccount(){}
    static String label(Context c,String id){return c.getSharedPreferences("streaming-accounts",Context.MODE_PRIVATE).getString(id,"");}
    static String sharing(String id){return id.equals("youtube") || id.equals("youtubetv") || id.equals("ytmusic")?
        " This may also sign everyone out of YouTube, YouTube TV and YouTube Music.":"";}
    static String[] watchDomains(WatchActivity.Service service){
        switch(service.id){
            case "disney":return new String[]{"disneyplus.com","bamgrid.com","dssott.com","disney-plus.net","disneystreaming.com"};
            case "hulu":return new String[]{"hulu.com","huluim.com","hulustream.com"};
            case "youtube":case "youtubetv":return new String[]{"youtube.com","tv.youtube.com","google.com","accounts.google.com"};
            default:return service.hosts;
        }
    }
    static Ui.Sheet show(Context c,Ui u,String id,String name,Runnable reset,Runnable changed){
        String nickname=label(c,id);
        Ui.Sheet s=u.sheet(name,"All riders share this sign-in.");
        s.body.addView(u.space(24));
        s.body.addView(u.listRow("Account label",nickname.isEmpty()?"Optional":nickname,u.glyph(R.drawable.ic_chevron,IDLE,20),()->s.close(()->{
            Ui.Sheet edit=u.sheet("Account label","This label only appears on the bike.");
            EditText field=u.input("Account label");field.setText(label(c,id));field.setFilters(new android.text.InputFilter[]{new android.text.InputFilter.LengthFilter(64)});
            edit.body.addView(field);edit.action("Cancel",Style.GHOST,null,true).action("Save",Style.PRIMARY,()->{
                c.getSharedPreferences("streaming-accounts",Context.MODE_PRIVATE).edit().putString(id,field.getText().toString().trim()).apply();if(changed!=null)changed.run();
            },true).show();
        })));
        s.leading("Reset sign-in",Style.DANGER,()->u.sheet("Reset "+name+"?","This signs everyone out and clears "+name+" site data on the bike."+sharing(id))
            .action("Cancel",Style.GHOST,null,true).action("Reset "+name,Style.DANGER,()->{
                c.getSharedPreferences("streaming-accounts",Context.MODE_PRIVATE).edit().remove(id).apply();reset.run();if(changed!=null)changed.run();
            },true).show());
        return s.action("Done",Style.PRIMARY,null,true).show(560);
    }
}
