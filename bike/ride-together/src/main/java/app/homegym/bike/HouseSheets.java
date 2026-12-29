package app.homegym.bike;

import android.text.InputType;
import android.view.*;
import android.widget.*;
import static app.homegym.bike.Ui.*;

/** A home's own numbers: a rider's goal for the week, what they save the prize for, and who won a month. */
final class HouseSheets {
    private HouseSheets(){}
    private static final int MOST=10080; // the minutes of a week

    /** The goal as one large number to change with two buttons, a tap on a usual one, or the keyboard. */
    static void goal(MainActivity a){
        Ui u=a.u;long current=a.house.goalMinutes(a.rider);
        Ui.Sheet s=u.sheet("Weekly Goal","Minutes from Monday to Sunday");
        EditText value=u.input("0");value.setInputType(InputType.TYPE_CLASS_NUMBER);value.setBackground(null);value.setGravity(Gravity.CENTER);value.setPadding(0,0,0,0);
        value.setTextSize(sp(132));value.setTypeface(Ui.face(NUMBER));value.setFontFeatureSettings("tnum");value.setLetterSpacing(-.02f);value.setSelectAllOnFocus(true);value.setHintTextColor(FAINT);
        value.setFilters(new android.text.InputFilter[]{new android.text.InputFilter.LengthFilter(5)});value.setContentDescription("Minutes per week");
        if(current>0)value.setText(Long.toString(current));
        String[] usual={"60","90","120","150","180"};LinearLayout chips=u.row();chips.setGravity(Gravity.CENTER);
        Runnable marks=()->{for(int i=0;i<usual.length;i++)u.selectChip((TextView)chips.getChildAt(i),usual[i].contentEquals(value.getText()));};
        for(int i=0;i<usual.length;i++){
            String minutes=usual[i];TextView chip=u.chip(minutes+" min",false,()->value.setText(minutes));chip.setMinHeight(u.m(84));LinearLayout.LayoutParams p=Ui.wrap();if(i>0)p.leftMargin=u.m(12);chips.addView(chip,p);
        }
        value.addTextChangedListener(new android.text.TextWatcher(){
            public void beforeTextChanged(CharSequence t,int at,int count,int after){}
            public void onTextChanged(CharSequence t,int at,int before,int count){}
            public void afterTextChanged(android.text.Editable t){marks.run();}
        });
        LinearLayout step=u.row();step.setGravity(Gravity.CENTER);step.setBaselineAligned(false);
        step.addView(u.iconButton(R.drawable.ic_remove,"Five minutes less",64,GLASS,TEXT,()->value.setText(Long.toString(Math.max(5,minutes(value)-5)))));
        step.addView(value,Ui.lp(u.m(440),u.m(170))); // "10080" fits
        step.addView(u.iconButton(R.drawable.rt_ic_add,"Five minutes more",64,GLASS,TEXT,()->value.setText(Long.toString(Math.min(MOST,minutes(value)+5)))));
        s.body.addView(u.space(20));s.body.addView(step);s.body.addView(u.space(16));s.body.addView(chips);java.util.function.Consumer<String> wrong=u.wrong(s.body,value);marks.run();
        step.setFocusableInTouchMode(true);step.requestFocus(); // the keyboard only comes for a tap on the number
        if(current>0)s.leading("Remove Goal",Style.DANGER,()->{a.house.removeGoal(a.rider);a.cloud.requestSync();a.show(a.screen);});
        s.action("Cancel",Style.SECONDARY,null,true);
        s.action("Save",Style.PRIMARY,()->{
            long minutes=minutes(value);if(minutes<1 || minutes>MOST){wrong.accept("Enter 1–10,080 minutes");return;}
            a.house.setGoal(a.rider,minutes);a.cloud.requestSync();s.dialog.dismiss();a.show(a.screen);
        },false);
        s.show(620);
    }
    /** A rider's max heart rate, typed or guessed from their age (which isn't kept). Rides already recorded keep their zones. */
    static void maxHeart(Ui u,Household house,String who,Runnable done){
        int current=house.typedMaxHeart(who);Ui.Sheet s=u.sheet("Max Heart Rate","It sets "+riderName(who)+"’s heart zones");
        EditText value=u.input("185");value.setInputType(InputType.TYPE_CLASS_NUMBER);value.setBackground(null);value.setGravity(Gravity.CENTER);value.setPadding(0,0,0,0);
        value.setTextSize(sp(132));value.setTypeface(Ui.face(NUMBER));value.setFontFeatureSettings("tnum");value.setLetterSpacing(-.02f);value.setSelectAllOnFocus(true);value.setHintTextColor(FAINT);
        value.setFilters(new android.text.InputFilter[]{new android.text.InputFilter.LengthFilter(3)});value.setContentDescription("Beats per minute");
        if(current>0)value.setText(Integer.toString(current));
        EditText age=u.input("Age");age.setInputType(InputType.TYPE_CLASS_NUMBER);age.setFilters(new android.text.InputFilter[]{new android.text.InputFilter.LengthFilter(3)});
        age.addTextChangedListener(new android.text.TextWatcher(){
            public void beforeTextChanged(CharSequence t,int at,int count,int after){}
            public void onTextChanged(CharSequence t,int at,int before,int count){}
            public void afterTextChanged(android.text.Editable t){int guess=Effort.maxFromAge((int)minutes(age));if(guess>0)value.setText(Integer.toString(guess));}
        });
        LinearLayout step=u.row();step.setGravity(Gravity.CENTER);step.setBaselineAligned(false);
        step.addView(u.iconButton(R.drawable.ic_remove,"One less",64,GLASS,TEXT,()->value.setText(Long.toString(Math.max(120,(minutes(value)==0?185:minutes(value))-1)))));
        step.addView(value,Ui.lp(u.m(340),u.m(170)));
        step.addView(u.iconButton(R.drawable.rt_ic_add,"One more",64,GLASS,TEXT,()->value.setText(Long.toString(Math.min(230,Math.max(120,(minutes(value)==0?185:minutes(value))+1))))));
        s.body.addView(u.space(20));s.body.addView(step);java.util.function.Consumer<String> wrong=u.wrong(s.body,value);
        s.body.addView(u.space(24));field(u,s.body,"Not sure? Your age gives a rough guess",age);
        step.setFocusableInTouchMode(true);step.requestFocus();
        if(current>0)s.leading("Remove",Style.DANGER,()->{house.setTypedMaxHeart(who,0);done.run();});
        s.action("Cancel",Style.SECONDARY,done,true);
        s.action("Save",Style.PRIMARY,()->{
            int bpm=(int)minutes(value);if(!Effort.validMax(bpm)){wrong.accept("Enter 120–230 beats per minute");return;}
            house.setTypedMaxHeart(who,bpm);s.dialog.dismiss();done.run();
        },false);
        s.show(620);
    }
    private static long minutes(EditText e){try{return Long.parseLong(e.getText().toString().trim());}catch(NumberFormatException x){return 0;}}

    /** Fund name and optional savings target for one rider's monthly winnings. */
    static void fund(MainActivity a,String who){
        Ui u=a.u;Ui.Sheet s=u.sheet(riderName(who)+"’s Fund","Where the prize goes when "+riderName(who)+" wins a month");
        EditText name=u.input("Savings");name.setText(a.house.fundName(who));
        EditText target=u.input("No goal");target.setInputType(InputType.TYPE_CLASS_NUMBER);if(a.house.fundTarget(who)>0)target.setText(Long.toString(a.house.fundTarget(who)));
        s.body.addView(u.space(30));field(u,s.body,"What it’s for",name);java.util.function.Consumer<String> unnamed=u.wrong(s.body,name);
        s.body.addView(u.space(24));field(u,s.body,"Goal in dollars, if there is one",target);java.util.function.Consumer<String> odd=u.wrong(s.body,target);
        s.action("Cancel",Style.SECONDARY,null,true);
        s.action("Save",Style.PRIMARY,()->{
            String n=name.getText().toString().trim();long t;
            if(n.isEmpty() || n.length()>40){unnamed.accept("Use 1–40 characters");return;}
            try{String raw=target.getText().toString().trim();t=raw.isEmpty()?0:Long.parseLong(raw);if(t<0||t>1000000)throw new NumberFormatException();}
            catch(NumberFormatException e){odd.accept("Enter whole dollars, or leave it empty");return;}
            a.house.setFund(who,n,t);a.cloud.requestSync();s.dialog.dismiss();a.show(a.screen);
        },false);
        s.show();
    }
    private static void field(Ui u,LinearLayout into,String label,EditText e){
        TextView l=u.text(label,sp(23),TERTIARY,MEDIUM);l.setLabelFor(e.getId());into.addView(l);into.addView(u.space(10));e.setContentDescription(label);into.addView(e,Ui.lp(-1,u.m(88)));
    }

    /** A month is over: its winner's face, what they won and what it goes to, and how it stood. */
    static void winner(MainActivity a,Prize.Month last){
        Ui u=a.u;int n=last.winners.size();
        StringBuilder to=new StringBuilder();
        for(String w:last.winners)to.append(to.length()>0?" · ":"").append(n>1?money(last.dollars.get(w))+" ":"").append("for ").append(riderName(w)).append("’s ").append(a.house.fundName(w)).append(" fund");
        Ui.Sheet s=u.sheet(n>1?"It’s a Tie":riderName(last.winners.get(0))+" Wins "+Ui.date(last.startMs+86400000L,"MMMM"),null);
        LinearLayout page=(LinearLayout)s.body.getParent(),faces=u.row();faces.setGravity(Gravity.CENTER);
        for(int i=0;i<n;i++){
            TextView face=u.avatar(last.winners.get(i),n>1?96:126);if(i>0)((LinearLayout.LayoutParams)face.getLayoutParams()).leftMargin=u.m(24);faces.addView(face);
        }
        LinearLayout.LayoutParams fp=Ui.lp(-1,-2);fp.bottomMargin=u.m(30);page.addView(faces,0,fp);((TextView)page.getChildAt(1)).setTextSize(sp(48));
        TextView prize=u.number(money(last.rule.dollars),sp(132));prize.setTextColor(GOLD);prize.setGravity(Gravity.CENTER_HORIZONTAL);
        LinearLayout.LayoutParams pp=Ui.tight(prize,.1f,Ui.lp(-1,-2));pp.topMargin+=u.m(26);s.body.addView(prize,pp);
        middle(u,s.body,to,26,TEXT,18);middle(u,s.body,BoardScreen.monthLine(last,Ui::riderName),23,TERTIARY,12);
        s.action("See the Board",Style.SECONDARY,()->a.show(MainActivity.Screen.BOARD),true).action("Done",Style.PRIMARY,null,true).show(600);
        Ui.pop(prize);
    }
    private static void middle(Ui u,LinearLayout into,CharSequence words,float px,int color,int above){
        TextView t=u.text(words,sp(px),color,MEDIUM);t.setGravity(Gravity.CENTER_HORIZONTAL);LinearLayout.LayoutParams p=Ui.lp(-1,-2);p.topMargin=u.m(above);into.addView(t,p);
    }
}
