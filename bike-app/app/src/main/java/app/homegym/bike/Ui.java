package app.homegym.bike;

import android.animation.*;
import android.app.Dialog;
import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.*;
import android.graphics.drawable.*;
import android.text.SpannableStringBuilder;
import android.text.Spanned;
import android.text.TextUtils;
import android.text.style.AbsoluteSizeSpan;
import android.text.style.ForegroundColorSpan;
import android.text.style.TypefaceSpan;
import android.view.*;
import android.view.animation.*;
import android.widget.*;
import java.util.Locale;

/**
 * The app's design system: one palette, one typeface family, one type scale, and the few components every
 * screen is built from. The layouts are drawn at 1920×1080 px; the bike is 1920×1080 at 240 dpi, so a design pixel is
 * 1/1.5 dp. {@link #m} converts design pixels, and the type scale below is written in design pixels ÷ 1.5.
 *
 * No boxes: sections are separated by whitespace and hairlines, never cards. No tinted icon chips, no status pills: status is
 * plain words after an 8 px coloured dot. Icons are monochrome line glyphs, inline with text or in the rail.
 */
final class Ui {
    // ---- Colour. Nothing else is used. ----
    static final int BG=0xff0b0c0e,          // the page
        SURFACE=0xff121418,                  // raised: the ride bar, sheets, side tabs
        LINE=0xff1e2126,                     // hairlines between rows, meter tracks
        RULE=0xff23262b,                     // column dividers, side-tab borders
        TEXT=0xfff4f4f5, SECONDARY=0xffc9ccd1, TERTIARY=0xff9aa0a8, IDLE=0xff7c818a,
        RED=0xffe5243b,                      // Start ride / Resume and destructive confirms only
        BLUE=0xff4aa3ff, BLUE_FILL=0xff2a6fc9, ORANGE=0xffff9a3d, ORANGE_FILL=0xffc46f22,
        GOLD=0xfff5c451,                     // the prize, the race line
        GREEN=0xff3dd68c;                    // connected / done
    // Control surfaces: the More circle's ring, the dark (Pause) pill and its edge, the grab handle, ring track.
    static final int OUTLINE=0xff2a2d33, DARK=0xff1b1e23, DARK_EDGE=0xff3a3d44, RING_TRACK=0xff1a1e24;
    // The same colours by what they say.
    static final int FAINT=IDLE, ACCENT=RED, SELECTED=TEXT, GOOD=GREEN, WARN=GOLD, DANGER=RED;

    // ---- Type: Barlow for words, Barlow Condensed SemiBold for every number of 40 px or more. ----
    static final String REGULAR="barlow", MEDIUM="barlow-medium", SEMIBOLD="barlow-semibold", BOLD="barlow-bold", CONDENSED="barlow-condensed";
    /** Type scale in sp (design px ÷ 1.5). */
    static final float T_HERO=76/1.5f,      // the Home hero's title
        T_PAGE=52/1.5f,                     // a screen's own title
        T_TITLE=28/1.5f, T_HEADLINE=28/1.5f,// section and sheet titles
        T_SUBHEAD=24/1.5f,                  // large body: hero meta, row titles
        T_BODY=22/1.5f, T_SECONDARY=22/1.5f,// body
        T_CAPTION=20/1.5f,                  // captions and notes
        T_OVERLINE=17/1.5f,                 // eyebrow labels (uppercase, letterspaced)
        T_LABEL=16/1.5f,                    // rail labels
        T_METRIC=15/1.5f;                   // metric labels (uppercase, letterspaced)
    /** Numbers (condensed): 240 timer, 112 large, 88 ring, 56 hero stats, 48 bar, 44 standings, 30 compact. */
    static final float N_HERO=112/1.5f, N_RING=88/1.5f, N_STAT=56/1.5f, N_LARGE=48/1.5f, N_MEDIUM=44/1.5f, N_SMALL=30/1.5f;
    // Spacing (dp) and radii. Pills are fully round; sheets have 28 px corners.
    static final int S4=32,R_PANEL=19;
    /** PRIMARY and LIGHT: the white pill (a screen's content action). START: the red pill (Start ride, Resume). DANGER: red, for a destructive confirm. SECONDARY: the dark pill with a hairline. GHOST: a text button. */
    enum Style {PRIMARY, SECONDARY, GHOST, DANGER, LIGHT, START}

    final Context context;
    private final float density;
    Ui(Context context){this.context=context;density=context.getResources().getDisplayMetrics().density;if(fonts==null)fonts=context.getApplicationContext();}

    static final int[] RIDER_COLORS=RiderProfiles.COLORS;
    static final int[] RIDER_FILLS={BLUE_FILL,ORANGE_FILL,0xff107a69,0xff7251c1,0xffb53b6c,0xff617921};
    static String riderName(String id){return Household.profiles().name(id);}
    static int riderColor(String id){return RIDER_COLORS[Household.profiles().color(id)];}
    static int riderFill(String id){return RIDER_FILLS[Household.profiles().color(id)];}
    TextView riderLabel(String id,float size){
        TextView t=text(riderName(id),size,TEXT,SEMIBOLD);
        t.setSingleLine(true);t.setEllipsize(android.text.TextUtils.TruncateAt.END);
        t.setContentDescription(riderName(id));
        return t;
    }
    static int alpha(int color,float a){return (Math.round(a*255)<<24)|(color&0xffffff);}
    int dp(float v){return Math.round(v*density);}
    /** A length from the 1920×1080 designs, in pixels on this screen. */
    int m(float designPx){return Math.round(designPx/1.5f*density);}
    /** A text size from the designs, in sp. */
    static float sp(float designPx){return designPx/1.5f;}

    // ---- Formatting (dates in the home's time zone, like the board: HomeTime) ----
    static String clock(long ms){return RideText.clock(ms);}
    static String span(long ms){long m=Math.max(0,ms/60000);if(ms<60000)return Math.max(0,ms/1000)+" s";return m>=60?(m/60)+"h "+(m%60)+"m":m+" min";}
    static String kj(double joules){return String.format(Locale.US,joules>=100000?"%.0f kJ":"%.1f kJ",joules/1000.0);}
    /** Formatters are costly to build and History formats several dates a row, so each thread keeps one per pattern and zone. */
    private static final ThreadLocal<java.util.HashMap<String,java.text.SimpleDateFormat>> DATES=ThreadLocal.withInitial(java.util.HashMap::new);
    static String date(long ms,String pattern){
        java.util.HashMap<String,java.text.SimpleDateFormat> mine=DATES.get();String zone=HomeTime.zone().getId(),key=zone+" "+pattern;java.text.SimpleDateFormat f=mine.get(key);
        if(f==null){f=new java.text.SimpleDateFormat(pattern,Locale.US);f.setTimeZone(java.util.TimeZone.getTimeZone(HomeTime.zone()));mine.put(key,f);}
        return f.format(new java.util.Date(ms));
    }
    /** Miles: hundredths under 100 mi. */
    static String miles(double meters){double mi=Math.max(0,meters)/RideEngine.METERS_PER_MILE;return String.format(Locale.US,mi>=100?"%.1f":"%.2f",mi);}
    static String money(long dollars){return String.format(Locale.US,"$%,d",dollars);}
    static String ago(long ms){
        long m=Math.max(0,(System.currentTimeMillis()-ms)/60000);
        return m<1?"just now":m<60?m+" min ago":m<1440?(m/60)+" h ago":date(ms,"MMM d");
    }

    // ---- Layout ----
    LinearLayout column(){LinearLayout v=new LinearLayout(context);v.setOrientation(LinearLayout.VERTICAL);return v;}
    LinearLayout row(){LinearLayout v=new LinearLayout(context);v.setOrientation(LinearLayout.HORIZONTAL);v.setGravity(Gravity.CENTER_VERTICAL);return v;}
    static LinearLayout.LayoutParams lp(int w,int h){return new LinearLayout.LayoutParams(w,h);}
    static LinearLayout.LayoutParams weight(float weight){return new LinearLayout.LayoutParams(0,-2,weight);}
    LinearLayout.LayoutParams margins(LinearLayout.LayoutParams p,int l,int t,int r,int b){p.setMargins(dp(l),dp(t),dp(r),dp(b));return p;}
    View gap(int dp){View v=new View(context);v.setLayoutParams(new LinearLayout.LayoutParams(dp(dp),dp(dp)));return v;}
    /** A gap in design pixels. */
    View space(float designPx){View v=new View(context);v.setLayoutParams(new LinearLayout.LayoutParams(m(designPx),m(designPx)));return v;}
    /** Horizontal spacer; 1px tall so it never inflates a row's height. */
    View fill(){View v=new View(context);v.setLayoutParams(new LinearLayout.LayoutParams(0,1,1));return v;}
    /** Wrap-content params, for children that must honour a parent's gravity (vertical stacks default to full width). */
    static LinearLayout.LayoutParams wrap(){return new LinearLayout.LayoutParams(-2,-2);}
    /** A 1 px hairline across (between rows). */
    View divider(){View v=new View(context);v.setBackgroundColor(LINE);v.setLayoutParams(new LinearLayout.LayoutParams(-1,1));return v;}
    /** A 1 px rule down (between columns). */
    View rule(){View v=new View(context);v.setBackgroundColor(RULE);v.setLayoutParams(new LinearLayout.LayoutParams(1,-1));return v;}

    // ---- Surfaces ----
    GradientDrawable shape(int color,float radiusDp){GradientDrawable d=new GradientDrawable();d.setColor(color);d.setCornerRadius(dp(radiusDp));return d;}
    GradientDrawable outline(int fill,int stroke,float radiusDp){GradientDrawable d=shape(fill,radiusDp);d.setStroke(1,stroke);return d;}
    Drawable pressable(Drawable content,float radiusDp){return new RippleDrawable(ColorStateList.valueOf(0x22ffffff),content,shape(0xffffffff,radiusDp));}
    /** Makes any view a rippling, press-scaling touch target (the ripple is the only shape it ever shows). */
    <T extends View> T tappable(T v,float radiusDp,Runnable action){
        v.setForeground(new RippleDrawable(ColorStateList.valueOf(0x18ffffff),null,shape(0xffffffff,radiusDp)));
        v.setClickable(true);v.setFocusable(true);v.setOnClickListener(x->action.run());press(v,.985f);return v;
    }

    // ---- Motion (all ValueAnimator-based, so the system "remove animations" setting turns them off) ----
    static final android.view.animation.Interpolator EASE=new DecelerateInterpolator(2.2f);
    static boolean motion(){return ValueAnimator.areAnimatorsEnabled();}
    /** Pressed controls shrink slightly, like a physical button. */
    static void press(View v,float scale){
        StateListAnimator s=new StateListAnimator();
        s.addState(new int[]{android.R.attr.state_pressed},ObjectAnimator.ofPropertyValuesHolder(v,PropertyValuesHolder.ofFloat(View.SCALE_X,scale),PropertyValuesHolder.ofFloat(View.SCALE_Y,scale)).setDuration(90));
        s.addState(new int[0],ObjectAnimator.ofPropertyValuesHolder(v,PropertyValuesHolder.ofFloat(View.SCALE_X,1f),PropertyValuesHolder.ofFloat(View.SCALE_Y,1f)).setDuration(160));
        v.setStateListAnimator(s);
    }
    /** Fade-and-rise entrance. */
    void enter(View v,long delay){
        if(!motion())return;
        v.setAlpha(0f);v.setTranslationY(dp(12));
        v.animate().alpha(1f).translationY(0).setStartDelay(delay).setDuration(320).setInterpolator(EASE).start();
    }
    /** Staggered entrance for each child of a container. */
    void stagger(ViewGroup parent,long first,long step){for(int i=0;i<parent.getChildCount();i++)enter(parent.getChildAt(i),first+i*step);}
    /** Soft breathing pulse for live state (the recording dot). Returns the animator so callers can stop it. */
    static ObjectAnimator pulse(View v){
        ObjectAnimator a=ObjectAnimator.ofPropertyValuesHolder(v,PropertyValuesHolder.ofFloat(View.ALPHA,1f,.35f));
        a.setDuration(900);a.setRepeatCount(ValueAnimator.INFINITE);a.setRepeatMode(ValueAnimator.REVERSE);if(motion())a.start();return a;
    }
    /** Quick overshoot "pop" for toggles. */
    static void pop(View v){
        if(!motion())return;
        v.setScaleX(.7f);v.setScaleY(.7f);v.animate().scaleX(1f).scaleY(1f).setDuration(300).setInterpolator(new OvershootInterpolator(2.5f)).start();
    }
    void clip(View v){v.setClipToOutline(true);}

    // ---- Typefaces: the one place that names font files ----
    private static Context fonts;
    private static final java.util.HashMap<String,Typeface> faces=new java.util.HashMap<>();
    static Typeface face(String family){
        if(family==null)family=REGULAR;
        Typeface t=faces.get(family);if(t!=null)return t;
        int res;
        switch(family){
            case MEDIUM:res=R.font.barlow_medium;break;
            case SEMIBOLD:res=R.font.barlow_semibold;break;
            case BOLD:res=R.font.barlow_bold;break;
            case CONDENSED:res=R.font.barlow_condensed_semibold;break;
            default:res=R.font.barlow_regular;
        }
        try{t=fonts.getResources().getFont(res);}catch(RuntimeException e){t=Typeface.DEFAULT;}
        faces.put(family,t);return t;
    }

    /**
     * TTR01/Android 10 can cache blank text runs in the shell even with full opacity and valid layout. Rasterizing each native
     * UI section together fixes cold starts as well as wake/resume; individual TextView layers still fail on the first draw.
     * Only use on native shell sections, never a container holding a WebView or an emulation surface.
     */
    void shellLayer(View section){
        if(context instanceof MainActivity && android.os.Build.VERSION.SDK_INT==29 && "PLTN-TTR01".equals(android.os.Build.MODEL))
            section.setLayerType(View.LAYER_TYPE_SOFTWARE,null);
    }

    // ---- Type ----
    TextView text(CharSequence s,float sp,int color,String family){
        TextView t=new TextView(context);t.setText(s);t.setTextSize(sp);t.setTextColor(color);
        t.setTypeface(face(family));t.setFontFeatureSettings("tnum");t.setIncludeFontPadding(false);
        t.setLineSpacing(0,1.12f);return t;
    }
    /** The Home hero's title: 76 px bold, tight. */
    TextView hero(CharSequence s){TextView t=text(s,T_HERO,TEXT,BOLD);t.setLetterSpacing(-1/76f);t.setLineSpacing(0,1.02f);return t;}
    /** A screen's own title: 52 px bold. */
    TextView pageTitle(CharSequence s){TextView t=text(s,T_PAGE,TEXT,BOLD);t.setLetterSpacing(-.5f/52f);return t;}
    /** Section and sheet titles: 28 px bold. */
    TextView title(CharSequence s){return text(s,T_TITLE,TEXT,BOLD);}
    TextView headline(CharSequence s){return text(s,T_HEADLINE,TEXT,BOLD);}
    TextView secondary(CharSequence s){TextView t=text(s,T_SECONDARY,SECONDARY,REGULAR);t.setLineSpacing(0,1.25f);return t;}
    TextView caption(CharSequence s){TextView t=text(s,T_CAPTION,TERTIARY,REGULAR);t.setLineSpacing(0,1.2f);return t;}
    /** Eyebrow labels: 17 px SemiBold, 3 px letterspacing, uppercase, tertiary. */
    TextView eyebrow(CharSequence s){TextView t=text(s.toString().toUpperCase(Locale.ROOT),T_OVERLINE,TERTIARY,SEMIBOLD);t.setLetterSpacing(3/17f);t.setSingleLine(true);return t;}
    /** Metric labels: 15 px SemiBold, 2.5 px letterspacing, uppercase. */
    TextView metricLabel(CharSequence s){TextView t=text(s.toString().toUpperCase(Locale.ROOT),T_METRIC,TERTIARY,SEMIBOLD);t.setLetterSpacing(2.5f/15f);t.setSingleLine(true);return t;}
    /** One line that shrinks (down to {@code minSp}) to fit its width instead of being cut off with "…". */
    static TextView fit(TextView t,int minSp){
        t.setMaxLines(1);t.setEllipsize(null);int max=Math.max(minSp+1,Math.round(t.getTextSize()/t.getResources().getDisplayMetrics().scaledDensity));
        t.setAutoSizeTextTypeUniformWithConfiguration(minSp,max,1,android.util.TypedValue.COMPLEX_UNIT_SP);return t;
    }
    /** Numbers: Barlow Condensed SemiBold with tabular figures. */
    TextView number(CharSequence s,float sp){TextView t=text(s,sp,TEXT,CONDENSED);t.setLineSpacing(0,1f);return t;}
    static TextView lines(TextView t,int max){t.setMaxLines(max);t.setEllipsize(TextUtils.TruncateAt.END);return t;}
    /** A number with its unit after it in quieter, smaller type ("26.02 mi"). Sizes in sp. */
    static CharSequence withUnit(String value,String unit,float unitSp,String unitFamily){
        SpannableStringBuilder b=new SpannableStringBuilder(value);if(unit==null || unit.isEmpty())return b;
        int from=b.length();b.append(unit.startsWith(" ")?unit:" "+unit);
        b.setSpan(new AbsoluteSizeSpan(Math.round(unitSp),true),from,b.length(),Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        b.setSpan(new ForegroundColorSpan(TERTIARY),from,b.length(),Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        if(unitFamily!=null)b.setSpan(new TypefaceSpan(face(unitFamily)),from,b.length(),Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        return b;
    }
    /** Words with one part in a colour and weight ("2.73 mi" in gold, then the rest). */
    static CharSequence emphasis(String lead,int color,String family,String rest){
        SpannableStringBuilder b=new SpannableStringBuilder(lead);
        b.setSpan(new ForegroundColorSpan(color),0,lead.length(),Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        b.setSpan(new TypefaceSpan(face(family)),0,lead.length(),Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        b.append(rest);return b;
    }

    // ---- Icons ----
    Drawable icon(int res,int color){Drawable d=context.getDrawable(res).mutate();d.setTint(color);return d;}
    /** An icon sized in design pixels. */
    ImageView glyph(int res,int color,float designPx){
        ImageView v=new ImageView(context);v.setImageDrawable(icon(res,color));v.setScaleType(ImageView.ScaleType.FIT_CENTER);
        v.setLayoutParams(new LinearLayout.LayoutParams(m(designPx),m(designPx)));v.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);return v;
    }
    /** An icon drawable at a size in design pixels, for compound drawables. */
    Drawable sized(int res,int color,float wPx,float hPx){Drawable d=icon(res,color);d.setBounds(0,0,m(wPx),m(hPx));return d;}

    // ---- Controls ----
    /**
     * Pill buttons. PRIMARY/LIGHT: white, 68 px tall, black 24 px bold. START/DANGER: red, 76 px, 26 px. SECONDARY: the dark pill with a
     * hairline (Pause). GHOST: a text button. Pass icon 0 for words only.
     */
    TextView button(String label,int icon,Style style,Runnable action){
        boolean red=style==Style.START || style==Style.DANGER,white=style==Style.PRIMARY || style==Style.LIGHT,ghost=style==Style.GHOST;
        TextView b=new Pill(context);b.setText(label);b.setTextSize(sp(red?26:ghost?22:24));b.setTypeface(face(BOLD));b.setIncludeFontPadding(false);
        b.setGravity(Gravity.CENTER);b.setSingleLine(true);
        int fg=white?BG:TEXT;b.setTextColor(fg);
        int h=m(red?76:68);
        Drawable bg=red?shape(RED,h):white?shape(0xffffffff,h):ghost?shape(0,h):outline(DARK,DARK_EDGE,h);
        b.setBackground(pressable(bg,h));
        b.setPadding(m(ghost?20:36),0,m(ghost?20:36),0);b.setMinHeight(h);b.setMinimumHeight(h);
        if(icon!=0){b.setCompoundDrawablesRelative(glyphFor(icon,fg),null,null,null);b.setCompoundDrawablePadding(m(14));}
        b.setClickable(true);b.setFocusable(true);b.setOnClickListener(v->action.run());press(b,.97f);return b;
    }
    /**
     * A pill's words and glyph as one centred group, 14 px apart, however wide the pill is (a TextView alone pins its drawable to
     * the left edge and centres only the words).
     */
    static final class Pill extends TextView {
        private int minSide=-1;
        Pill(Context c){super(c);}
        @Override public void setPadding(int l,int t,int r,int b){if(!centring)minSide=Math.max(0,Math.min(l,r));super.setPadding(l,t,r,b);}
        private boolean centring;
        @Override protected void onMeasure(int w,int h){
            super.onMeasure(w,h);
            Drawable d=getCompoundDrawablesRelative()[0];if(d==null || minSide<0)return;
            int content=Math.round(d.getBounds().width()+getCompoundDrawablePadding()+getPaint().measureText(getText().toString()))+2;
            int side=Math.max(minSide,(getMeasuredWidth()-content)/2);
            if(side!=getPaddingLeft() || side!=getPaddingRight()){centring=true;super.setPadding(side,getPaddingTop(),side,getPaddingBottom());centring=false;super.onMeasure(w,h);}
        }
    }
    /** Solid glyphs (play, pause) keep their 18×20 shape; line icons sit at 22 px. */
    private Drawable glyphFor(int icon,int color){return icon==R.drawable.ic_play || icon==R.drawable.ic_pause?sized(icon,color,18,20):sized(icon,color,24,24);}
    /** Re-labels a pill made by {@link #button} (and its glyph), without rebuilding it. */
    void relabel(TextView b,String label,int icon){
        if(!label.contentEquals(b.getText()))b.setText(label);
        b.setCompoundDrawablesRelative(icon==0?null:glyphFor(icon,b.getCurrentTextColor()),null,null,null);
    }
    /** A text link with a chevron. */
    LinearLayout link(String label,Runnable action){
        LinearLayout l=row();l.addView(text(label,sp(22),TEXT,SEMIBOLD));l.addView(space(8));l.addView(glyph(R.drawable.ic_chevron,TEXT,16));
        l.setPadding(0,m(12),0,m(12));l.setContentDescription(label);tappable(l,8,action);return l;
    }
    /** A quiet text action at the end of a section head ("Edit goal"). */
    TextView quietLink(String label,Runnable action){
        TextView t=text(label,sp(20),SECONDARY,SEMIBOLD);t.setPadding(m(12),m(10),0,m(10));t.setContentDescription(label);tappable(t,8,action);return t;
    }
    static void enable(View v,boolean enabled){v.setEnabled(enabled);v.setAlpha(enabled?1f:.38f);}
    /** The 76 px outline circle with a chevron up: More. */
    ImageView moreButton(String description,Runnable action){
        ImageView v=new ImageView(context);v.setImageDrawable(icon(R.drawable.ic_expand_less,SECONDARY));v.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
        int pad=m(27);v.setPadding(pad,pad,pad,pad);
        v.setBackground(pressable(outline(0,OUTLINE,m(38)),m(38)));v.setContentDescription(description);
        v.setLayoutParams(new LinearLayout.LayoutParams(m(76),m(76)));
        v.setClickable(true);v.setFocusable(true);v.setOnClickListener(x->action.run());press(v,.94f);return v;
    }
    /**
     * Icon-only control. With {@code fill} 0 it's the bare glyph; otherwise the outline circle (never a tinted chip). Always
     * carries a spoken/automation label.
     */
    ImageView iconButton(int icon,String description,int sizeDp,int fill,int tint,Runnable action){
        ImageView v=new ImageView(context);v.setImageDrawable(icon(icon,tint));v.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
        int pad=Math.round(dp(sizeDp)*.3f);v.setPadding(pad,pad,pad,pad);
        float r=sizeDp/2f;v.setBackground(pressable(fill==0?shape(0,r):outline(0,OUTLINE,r),r));v.setContentDescription(description);
        v.setLayoutParams(new LinearLayout.LayoutParams(dp(sizeDp),dp(sizeDp)));
        v.setClickable(true);v.setFocusable(true);v.setOnClickListener(x->action.run());press(v,.92f);return v;
    }
    /** A filter: plain words, the chosen one white with a short underline. No chip. */
    TextView chip(String label,boolean selected,Runnable action){
        TextView c=text(label,sp(22),selected?TEXT:IDLE,SEMIBOLD);c.setGravity(Gravity.CENTER);c.setSingleLine(true);
        c.setBackground(selected?underline():null);c.setPadding(m(4),0,m(4),0);
        c.setMinHeight(dp(44));c.setMinimumHeight(dp(44));c.setSelected(selected);
        c.setClickable(true);c.setFocusable(true);c.setOnClickListener(v->action.run());press(c,.96f);return c;
    }
    void selectChip(TextView chip,boolean selected){
        chip.setSelected(selected);
        chip.setTextColor(selected?TEXT:IDLE);
        chip.setBackground(selected?underline():null);
    }
    /** A 3 px white rule under the chosen filter's words. */
    private Drawable underline(){
        GradientDrawable line=shape(TEXT,2);LayerDrawable l=new LayerDrawable(new Drawable[]{line});
        l.setLayerHeight(0,m(3));l.setLayerGravity(0,Gravity.BOTTOM|Gravity.FILL_HORIZONTAL);l.setLayerInsetBottom(0,m(2));return l;
    }
    interface Choice {void chosen(int index);}
    /** Segmented choice: words in a row, the chosen one white and underlined. */
    LinearLayout segmented(String[] labels,int selected,Choice onChoose){
        LinearLayout track=row();
        for(int i=0;i<labels.length;i++){
            final int index=i;
            if(i>0)track.addView(space(36));
            TextView t=chip(labels[i],i==selected,()->onChoose.chosen(index));
            track.addView(t,new LinearLayout.LayoutParams(-2,dp(44)));
        }
        return track;
    }
    /**
     * Status in words: an 8 px dot of {@code bg} (or {@code fg} when bg is dark) and the words in it. Never a filled pill.
     * The colour that reads on the page is used for both.
     */
    TextView badge(String label,int fg,int bg){
        int color=Color.alpha(bg)<40 || luminance(bg)<.12?fg:bg;
        if(luminance(color)<.12)color=SECONDARY;
        TextView b=text(label.toUpperCase(Locale.ROOT),sp(15),color,SEMIBOLD);b.setLetterSpacing(2/15f);b.setSingleLine(true);
        GradientDrawable d=new GradientDrawable();d.setShape(GradientDrawable.OVAL);d.setColor(color);d.setSize(m(8),m(8));
        b.setCompoundDrawablesRelativeWithIntrinsicBounds(d,null,null,null);b.setCompoundDrawablePadding(m(10));b.setGravity(Gravity.CENTER_VERTICAL);
        return b;
    }
    private static double luminance(int c){return (0.2126*((c>>16)&255)+0.7152*((c>>8)&255)+0.0722*(c&255))/255.0;}
    /** "● Bike connected": an 8 px dot and the words, 20 px secondary. */
    LinearLayout status(int color,String words){
        LinearLayout r=row();View d=dot(color,0);d.setLayoutParams(new LinearLayout.LayoutParams(m(8),m(8)));r.addView(d);r.addView(space(10));
        TextView t=text(words,sp(20),SECONDARY,REGULAR);t.setSingleLine(true);r.addView(t);return r;
    }
    /**
     * Rider identity: their initial on their colour.
     */
    TextView avatar(String rider,int sizeDp){
        int px=dp(sizeDp);
        String name=riderName(rider);
        String initial=name.substring(0,name.offsetByCodePoints(0,1)).toUpperCase(Locale.ROOT);
        TextView a=text(initial,sizeDp*.46f,0xffffffff,BOLD);a.setGravity(Gravity.CENTER);a.setLayoutParams(new LinearLayout.LayoutParams(px,px));
        a.setContentDescription(name);
        GradientDrawable d=new GradientDrawable();d.setShape(GradientDrawable.OVAL);d.setColor(riderFill(rider));a.setBackground(d);return a;
    }
    View dot(int color,int sizeDp){
        View v=new View(context);GradientDrawable d=new GradientDrawable();d.setShape(GradientDrawable.OVAL);d.setColor(color);v.setBackground(d);
        v.setLayoutParams(new LinearLayout.LayoutParams(dp(sizeDp),dp(sizeDp)));return v;
    }
    /** A text field: words on a hairline, no box. */
    EditText input(String hint){
        EditText e=new EditText(context);e.setHint(hint);e.setTextColor(TEXT);e.setHintTextColor(IDLE);e.setTextSize(sp(26));e.setSingleLine(true);
        e.setTypeface(face(MEDIUM));
        GradientDrawable line=shape(DARK_EDGE,0);LayerDrawable l=new LayerDrawable(new Drawable[]{line});l.setLayerHeight(0,dp(1.5f));l.setLayerGravity(0,Gravity.BOTTOM|Gravity.FILL_HORIZONTAL);
        e.setBackground(l);e.setPadding(0,0,0,m(8));e.setMinHeight(dp(52));return e;
    }
    /** A metric: its label over the number, the unit after the number. */
    LinearLayout stat(String label,TextView value,String unit){
        LinearLayout s=column();s.addView(metricLabel(label),wrap());s.addView(space(4));
        LinearLayout r=row();r.setGravity(Gravity.BOTTOM);r.addView(value);
        if(unit!=null && !unit.isEmpty()){TextView u=text(" "+unit,sp(22),TERTIARY,REGULAR);u.setPadding(0,0,0,m(4));r.addView(u);}
        s.addView(r,wrap());return s; // wrap: a match-parent child wouldn't count toward the column's width, and a long value would be cut
    }
    /** A section's head: its eyebrow on the left, a short note or action on the right, on one baseline. */
    LinearLayout sectionHead(String eyebrow,View end){
        LinearLayout h=row();h.setGravity(Gravity.CENTER_VERTICAL);h.setMinimumHeight(m(46)); // the same height with or without a link, so heads line up
        h.addView(this.eyebrow(eyebrow),weight(1));
        if(end!=null)h.addView(end);return h;
    }
    /**
     * A list row: words on the left, a value, toggle or chevron on the right, a hairline under it. Tappable when {@code action}
     * is set. Every row in every sheet is one of these.
     */
    LinearLayout listRow(CharSequence label,CharSequence detail,View end,Runnable action){
        LinearLayout r=row();r.setMinimumHeight(dp(64));r.setPadding(0,m(18),0,m(18));
        LinearLayout words=column();
        TextView l=text(label,sp(24),TEXT,MEDIUM);words.addView(l);
        if(detail!=null && detail.length()>0){words.addView(space(6));TextView d=text(detail,sp(20),TERTIARY,REGULAR);d.setLineSpacing(0,1.2f);words.addView(d);}
        r.addView(words,new LinearLayout.LayoutParams(0,-2,1));
        if(end!=null){r.addView(space(24));r.addView(end);}
        else if(action!=null){r.addView(space(24));r.addView(glyph(R.drawable.ic_chevron,IDLE,20));}
        if(action!=null){r.setContentDescription(label);tappable(r,8,action);}
        return r;
    }
    /** The value at a row's end: 22 px tertiary. */
    TextView rowValue(CharSequence s){return text(s,sp(22),TERTIARY,REGULAR);}
    /** Rows with hairlines between them (none after the last). */
    void rows(LinearLayout into,View... items){for(int i=0;i<items.length;i++){if(i>0)into.addView(divider());into.addView(items[i]);}}

    /** Over video: a quiet backing for a readout or a notice (SURFACE at 92 %, a hairline). */
    Drawable overVideo(float radiusDp){GradientDrawable d=shape(alpha(SURFACE,.92f),radiusDp);d.setStroke(1,RULE);return d;}
    /** Puts an 8 px status dot of {@code color} before a TextView's words, keeping its other drawables. */
    void dotted(TextView t,int color){
        GradientDrawable d=new GradientDrawable();d.setShape(GradientDrawable.OVAL);d.setColor(color);d.setSize(m(8),m(8));
        Drawable[] c=t.getCompoundDrawablesRelative();t.setCompoundDrawablesRelativeWithIntrinsicBounds(d,c[1],c[2],c[3]);t.setCompoundDrawablePadding(m(10));
    }
    /** Rounded horizontal meter with one or more coloured segments (fractions of the full width). */
    static final class Meter extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private final RectF rect=new RectF();
        private float[] parts={0};private int[] colors={TEXT};private int track=LINE;private float shown=1f;private boolean grown;
        Meter(Context c){super(c);}
        Meter set(float fraction,int color){return segments(new float[]{fraction},new int[]{color});}
        Meter segments(float[] fractions,int[] segmentColors){parts=fractions;colors=segmentColors;invalidate();return this;}
        /** Fills from empty the first time the meter appears. */
        @Override protected void onAttachedToWindow(){
            super.onAttachedToWindow();
            if(grown || !motion())return;grown=true;
            ValueAnimator a=ValueAnimator.ofFloat(0f,1f);a.setDuration(700);a.setStartDelay(120);a.setInterpolator(EASE);
            a.addUpdateListener(x->{shown=(float)x.getAnimatedValue();invalidate();});shown=0f;a.start();
        }
        Meter track(int color){track=color;invalidate();return this;}
        @Override protected void onDraw(Canvas canvas){
            float h=getHeight(),w=getWidth(),r=h/2f;paint.setColor(track);rect.set(0,0,w,h);canvas.drawRoundRect(rect,r,r,paint);
            float x=0;int saved=canvas.save();Path clip=new Path();clip.addRoundRect(rect,r,r,Path.Direction.CW);canvas.clipPath(clip);
            for(int i=0;i<parts.length;i++){
                float width=Math.max(0,Math.min(1,parts[i]))*w*shown;if(width<=0)continue;
                paint.setColor(colors[i]);rect.set(x,0,Math.min(w,x+width),h);
                if(parts.length==1)canvas.drawRoundRect(rect,r,r,paint);else canvas.drawRect(rect,paint);
                x+=width+(i<parts.length-1?Math.max(2,h/3):0);
            }
            canvas.restoreToCount(saved);
        }
    }
    /** A 6 px meter (all the bars are 6 px). */
    Meter meter(){Meter m=new Meter(context);m.setLayoutParams(new LinearLayout.LayoutParams(-1,m(6)));return m;}

    /**
     * Big numbers sit tight (line-height 0.86–0.9): negative margins trim the font's ascent and descent down to
     * the digits, plus {@code padEm} of the size on each side. For a LinearLayout child.
     */
    static LinearLayout.LayoutParams tight(TextView t,float padEm,LinearLayout.LayoutParams p){
        Paint paint=new Paint();paint.setTypeface(t.getTypeface());paint.setTextSize(t.getTextSize());
        Paint.FontMetrics fm=paint.getFontMetrics();Rect r=new Rect();paint.getTextBounds("0",0,1,r);
        float pad=t.getTextSize()*padEm;
        p.topMargin=-Math.max(0,Math.round(-fm.ascent+r.top-pad));
        p.bottomMargin=-Math.max(0,Math.round(fm.descent-r.bottom-pad));
        return p;
    }
    // ---- Sheets: one style for every menu, panel and question ----
    /**
     * Every sheet: a panel on SURFACE that rises from the bottom (28 px top corners) or drops from the top (Control Center), a
     * 28 px title and plain rows. {@link #sheet} is a centred bottom sheet with a message and its actions; {@link #panel} is the
     * full-width pull-up (or pull-down) that follows a finger. Tapping the scrim, Back, or swiping the panel toward its edge closes it.
     */
    final class Sheet {
        final Dialog dialog;
        /** Where content goes: the padded page above the actions in a question sheet, the scrolling column in a panel. */
        LinearLayout body;final LinearLayout actions;
        /** The sliding panel, its scrim, its scroller and which edge it comes from. */
        Drag panel;View scrim;ScrollView scroll;int edge;private boolean closing;private Runnable afterClose;
        private int width=-1;
        /** A question or a short form: title, message, body and actions, rising from the bottom centre. */
        Sheet(String title,CharSequence message){
            this(Gravity.BOTTOM,.9f);width=620;
            LinearLayout page=column();page.setPadding(m(56),m(4),m(56),m(40));body.addView(page,new LinearLayout.LayoutParams(-1,-2));
            page.addView(title(title));
            if(message!=null && message.length()>0){page.addView(space(14));TextView t=text(message,sp(22),SECONDARY,REGULAR);t.setLineSpacing(0,1.3f);page.addView(t);}
            LinearLayout content=column();page.addView(content,new LinearLayout.LayoutParams(-1,-2));
            actions.setGravity(Gravity.END|Gravity.CENTER_VERTICAL);page.addView(actions,margins(lp(-1,-2),0,S4,0,0));
            body=content;
        }
        Sheet action(String label,Style style,Runnable run,boolean dismiss){
            if(actions.getChildCount()>0)actions.addView(space(24));
            Style shown=style==Style.SECONDARY?Style.GHOST:style;
            actions.addView(button(label,0,shown,()->{if(dismiss)dialog.dismiss();if(run!=null)run.run();}));return this;
        }
        /** Puts a destructive or secondary action on the far left, as words (a destructive one in red). */
        Sheet leading(String label,Style style,Runnable run){
            TextView b=button(label,0,Style.GHOST,()->{dialog.dismiss();run.run();});
            if(style==Style.DANGER)b.setTextColor(RED);
            actions.addView(b,0);actions.addView(fill(),1);return this;
        }
        Sheet show(int widthDp){width=widthDp;return show();}
        Sheet show(){
            Window w=dialog.getWindow();
            if(w!=null && context instanceof MainActivity)Studio.fullScreen(w);
            dialog.show();
            if(w!=null)w.setLayout(-1,-1);
            if(width>0 && edge==Gravity.BOTTOM){
                FrameLayout.LayoutParams p=(FrameLayout.LayoutParams)panel.getLayoutParams();
                p.width=Math.min(context.getResources().getDisplayMetrics().widthPixels,Math.round(dp(width)*1.15f));p.gravity=Gravity.BOTTOM|Gravity.CENTER_HORIZONTAL;panel.setLayoutParams(p);
            }
            slideIn();return this;
        }
        /** A full-width panel from the bottom ({@link Gravity#BOTTOM}, pull-up) or top (pull-down) edge over a dimmed scrim. */
        Sheet(int edge,float maxFraction){
            this.edge=edge;boolean top=edge==Gravity.TOP;
            dialog=new Dialog(context,android.R.style.Theme_Material_NoActionBar){
                @Override public void dismiss(){
                    boolean now=!isShowing() || !motion() || (context instanceof android.app.Activity && ((android.app.Activity)context).isFinishing());
                    if(now){closing=true;gone();return;}
                    if(closing)return;closing=true;slideOut(this::gone);
                }
                private void gone(){
                    try{super.dismiss();}catch(RuntimeException ignored){} // the host may have finished while the panel slid away
                    Runnable after=afterClose;afterClose=null;if(after!=null)after.run();
                }
            };
            FrameLayout frame=new FrameLayout(context);
            scrim=new View(context);scrim.setBackgroundColor(0x99000000);scrim.setOnClickListener(v->dialog.dismiss());
            scrim.setContentDescription("Close");frame.addView(scrim,new FrameLayout.LayoutParams(-1,-1));
            panel=new Drag();panel.maxHeight=Math.round(context.getResources().getDisplayMetrics().heightPixels*maxFraction);
            GradientDrawable bg=new GradientDrawable();bg.setColor(SURFACE);float r=m(28);
            bg.setCornerRadii(top?new float[]{0,0,0,0,r,r,r,r}:new float[]{r,r,r,r,0,0,0,0});panel.setBackground(bg);panel.setClickable(true);
            View handle=new View(context);handle.setBackground(shape(DARK_EDGE,3));
            FrameLayout grip=new FrameLayout(context);grip.addView(handle,new FrameLayout.LayoutParams(m(48),m(5),Gravity.CENTER));
            scroll=new ScrollView(context);scroll.setVerticalScrollBarEnabled(false);scroll.setOverScrollMode(View.OVER_SCROLL_NEVER);
            body=column();scroll.addView(body);actions=row();
            if(!top)panel.addView(grip,lp(-1,m(36)));
            panel.addView(scroll,new LinearLayout.LayoutParams(-1,0,1));
            if(top)panel.addView(grip,lp(-1,m(36)));
            frame.addView(panel,new FrameLayout.LayoutParams(-1,-2,top?Gravity.TOP:Gravity.BOTTOM));
            dialog.setContentView(frame);
            Window w=dialog.getWindow();
            if(w!=null){w.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));w.setDimAmount(0f);w.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
                w.setWindowAnimations(0);w.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);}
        }
        /** Slides the panel away and runs {@code after} once it's gone (navigation waits, so the move reads as one gesture). */
        void close(Runnable after){if(!closing)afterClose=after;dialog.dismiss();}
        private float offscreen(){return (edge==Gravity.TOP?-1:1)*Math.max(panel.getHeight(),dp(200));}
        private void slideIn(){
            if(!motion())return;
            scrim.setAlpha(0f);panel.setAlpha(0f);
            panel.getViewTreeObserver().addOnPreDrawListener(new ViewTreeObserver.OnPreDrawListener(){public boolean onPreDraw(){
                panel.getViewTreeObserver().removeOnPreDrawListener(this);
                panel.setTranslationY(offscreen());panel.setAlpha(1f);
                panel.animate().translationY(0).setDuration(260).setInterpolator(EASE).start();
                scrim.animate().alpha(1f).setDuration(240).setInterpolator(EASE).start();return true;}});
        }
        private void slideOut(Runnable end){
            panel.animate().translationY(offscreen()).setDuration(220).setInterpolator(EASE).withEndAction(end).start();
            scrim.animate().alpha(0f).setDuration(220).setInterpolator(EASE).start();
        }
        /** The panel: follows a finger toward its edge, and closes past a third of its height or on a fling. */
        final class Drag extends LinearLayout {
            int maxHeight;private float downX,downY,offset;private boolean dragging;private VelocityTracker velocity;
            private final int slop=ViewConfiguration.get(context).getScaledTouchSlop();
            Drag(){super(context);setOrientation(VERTICAL);}
            @Override protected void onMeasure(int w,int h){
                if(maxHeight>0)h=MeasureSpec.makeMeasureSpec(Math.min(maxHeight,MeasureSpec.getSize(h)),MeasureSpec.AT_MOST);super.onMeasure(w,h);
            }
            /** Positive when the finger moves toward the panel's own edge (closing). */
            private float toward(float dy){return edge==Gravity.TOP?-dy:dy;}
            @Override public boolean onInterceptTouchEvent(MotionEvent e){
                if(e.getActionMasked()==MotionEvent.ACTION_DOWN){downX=e.getRawX();downY=e.getRawY();dragging=false;track(e,true);return false;}
                if(e.getActionMasked()==MotionEvent.ACTION_MOVE){
                    float dy=e.getRawY()-downY,dx=e.getRawX()-downX;track(e,false);
                    boolean canScroll=scroll!=null && scroll.canScrollVertically(edge==Gravity.TOP?1:-1);
                    if(toward(dy)>slop*1.5f && Math.abs(dy)>Math.abs(dx)*1.4f && !canScroll){dragging=true;downY=e.getRawY();return true;}
                }
                return false;
            }
            @Override public boolean onTouchEvent(MotionEvent e){
                switch(e.getActionMasked()){
                    case MotionEvent.ACTION_DOWN:downX=e.getRawX();downY=e.getRawY();track(e,true);dragging=true;return true;
                    case MotionEvent.ACTION_MOVE:
                        if(!dragging)return true;track(e,false);
                        offset=Math.max(0,toward(e.getRawY()-downY));setTranslationY(edge==Gravity.TOP?-offset:offset);
                        scrim.setAlpha(1f-Math.min(1f,offset/Math.max(1,getHeight())));return true;
                    case MotionEvent.ACTION_UP:case MotionEvent.ACTION_CANCEL:{
                        if(!dragging)return true;dragging=false;track(e,false);
                        float speed=0;if(velocity!=null){velocity.computeCurrentVelocity(1000);speed=toward(velocity.getYVelocity());velocity.recycle();velocity=null;}
                        if(offset>getHeight()/3f || speed>dp(900))dialog.dismiss();
                        else{animate().translationY(0).setDuration(200).setInterpolator(EASE).start();scrim.animate().alpha(1f).setDuration(200).start();}
                        offset=0;return true;
                    }
                }
                return super.onTouchEvent(e);
            }
            /** Velocity in screen coordinates, since the panel itself moves under the finger. */
            private void track(MotionEvent e,boolean restart){
                if(restart && velocity!=null){velocity.recycle();velocity=null;}
                if(velocity==null)velocity=VelocityTracker.obtain();
                MotionEvent m=MotionEvent.obtain(e);m.setLocation(e.getRawX(),e.getRawY());velocity.addMovement(m);m.recycle();
            }
        }
    }
    /** A question or short form as a bottom sheet: add content to {@code body}, then actions, then show. */
    Sheet sheet(String title,CharSequence message){return new Sheet(title,message);}
    /** A pull-up (edge {@link Gravity#BOTTOM}) or pull-down ({@link Gravity#TOP}) panel; call {@code show()} once {@code body} is filled. */
    Sheet panel(int edge,float maxFraction){return new Sheet(edge,maxFraction);}
    /** A panel's head: the 28 px title (and a line under it), with an optional view at the end. */
    LinearLayout sheetHead(String title,CharSequence note,View end){
        LinearLayout h=row();LinearLayout t=column();t.addView(title(title));
        if(note!=null && note.length()>0){t.addView(space(8));t.addView(text(note,sp(20),TERTIARY,REGULAR));}
        h.addView(t,weight(1));if(end!=null)h.addView(end);return h;
    }

    /** Progress ring: an earlier part, then a newer part (saved minutes this week, then this ride's), on a quiet track. */
    static final class Ring extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private final RectF oval=new RectF();
        private float base,extra;private int color=BLUE;
        Ring(Context c,float strokePx){super(c);paint.setStyle(Paint.Style.STROKE);paint.setStrokeCap(Paint.Cap.ROUND);paint.setStrokeWidth(strokePx);}
        Ring set(float earlier,float newer,int ringColor){
            if(earlier==base && newer==extra && ringColor==color)return this;
            base=Math.max(0,Math.min(1,earlier));extra=Math.max(0,Math.min(1-base,newer));color=ringColor;invalidate();return this;
        }
        @Override protected void onDraw(Canvas c){
            float s=paint.getStrokeWidth()/2f;oval.set(s,s,getWidth()-s,getHeight()-s);
            paint.setColor(RING_TRACK);c.drawArc(oval,0,360,false,paint);
            if(base+extra>0){paint.setColor(color);c.drawArc(oval,-90,Math.max(1,(base+extra)*360),false,paint);}
        }
    }

    /** On/off switch; the row around it is the touch target. */
    View toggle(boolean on){
        FrameLayout t=new FrameLayout(context);t.setBackground(shape(on?GREEN:OUTLINE,15));
        View knob=new View(context);GradientDrawable k=new GradientDrawable();k.setShape(GradientDrawable.OVAL);k.setColor(on?BG:TERTIARY);knob.setBackground(k);
        t.addView(knob,new FrameLayout.LayoutParams(dp(22),dp(22),Gravity.CENTER_VERTICAL|(on?Gravity.END:Gravity.START)));t.setPadding(dp(4),0,dp(4),0);
        t.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);t.setLayoutParams(new LinearLayout.LayoutParams(dp(52),dp(30)));return t;
    }

    /** Celebration burst for a monthly prize. Draws once, then removes itself. */
    static final class Confetti extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private final float[][] p;private final int[] colors={RED,GOLD,BLUE,ORANGE,TEXT};
        private long start;
        Confetti(Context c){
            super(c);java.util.Random r=new java.util.Random();p=new float[140][7];
            for(float[] q:p){q[0]=r.nextFloat();q[1]=-r.nextFloat()*.5f;q[2]=(r.nextFloat()-.5f)*.25f;q[3]=.35f+r.nextFloat()*.55f;q[4]=r.nextFloat()*360;q[5]=(r.nextFloat()-.5f)*720;q[6]=r.nextInt(5);}
            setLayerType(LAYER_TYPE_HARDWARE,null);
        }
        @Override protected void onDraw(Canvas canvas){
            if(start==0)start=System.currentTimeMillis();
            float t=(System.currentTimeMillis()-start)/1000f,w=getWidth(),h=getHeight(),size=w/160f;
            if(t>3.2f){ViewGroup parent=(ViewGroup)getParent();if(parent!=null)parent.post(()->parent.removeView(this));return;}
            int fade=(int)(255*Math.max(0,Math.min(1,(3.2f-t)/.8f)));
            for(float[] q:p){
                float x=(q[0]+q[2]*t)*w,y=(q[1]+q[3]*t+.18f*t*t)*h;
                paint.setColor(colors[(int)q[6]]);paint.setAlpha(fade);
                canvas.save();canvas.translate(x,y);canvas.rotate(q[4]+q[5]*t);canvas.drawRect(-size,-size*.45f,size,size*.45f,paint);canvas.restore();
            }
            postInvalidateOnAnimation();
        }
    }
}
