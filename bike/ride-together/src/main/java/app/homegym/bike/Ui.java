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
 * The bike's side of Pelotonal's one look, the same as the Tonal trainer's (its Look.java) and the iPhone's: a black ground, one
 * family of letters, pictures without writing on them, and the colour of the person only on what comes next and on their own
 * numbers. Both machines have 1080-line screens of about the same size, so a pixel here is a pixel there. The mockups are drawn at
 * 1920×1080; the bike is 1920×1080 at 240 dpi, so a mockup pixel is 1/1.5 dp. {@link #m} converts mockup pixels, {@link #sp} text.
 *
 * Open pages: space, large pictures and thin lines hold a page together, not boxes. Title Case for the names of pages, sections
 * and sheets and for buttons, sentence case for the rest, never capitals only; " · " between facts; big figures with a small grey
 * unit. Icons are the trainer's marks: round lines of one weight.
 */
final class Ui {
    // ---- Colour. Nothing else is used. ----
    static final int BG=0xff000000,          // the page
        SURFACE=0xff1c1c1e,                  // quiet pills and fields on the page, and every sheet
        RAISED=0xff2c2c2e,                   // the same things on a sheet; the empty part of bars and rings
        THUMB=0xff55555a,                    // the chosen one of a few, a switch that's off, grab handles
        GLASS=0xd9242426, GLASS_EDGE=0x24ffffff, // what floats over a page: round buttons, and what stands over video
        NOTE=0xff242426,                     // what floats over a page's words: the dock and what stands beside it, notes
        DIM=0xb8000000,                      // the page behind a sheet
        LINE=0xff29292c,                     // hairlines
        TEXT=0xffffffff, SECONDARY=0xffc7c7cc, TERTIARY=0xff98989f, IDLE=0xff7d7d84, // words, softer, quiet, not there
        FAINT=0xff5f5f65,                    // decoration only: too dark to read
        RED=0xffff4d49, DANGER=0xffff6961,   // the live dot; words that delete or end something
        GOLD=0xffffc83d, WARN=GOLD,          // the prize; a warning
        GREEN=0xff30d158, GOOD=GREEN,        // connected, done
        BLUE=0xff50a5ff, ORANGE=0xffffa416;
    /** Heart zones 1 to 5, the same on every page, on the iPhone and on the Watch. */
    static final int[] ZONES=Effort.ZONE_COLORS;

    // ---- Type: Inter for words, Inter Display for titles and every large number (the trainer's own files). ----
    static final String REGULAR="regular", MEDIUM="medium", SEMIBOLD="semibold", TITLE="title", BOLD="heavy", NUMBER="number";
    /** Type scale in sp (mockup px ÷ 1.5). */
    static final float T_PAGE=60/1.5f,      // a page's own title
        T_HEADING=36/1.5f,                  // a section on a page
        T_TITLE=38/1.5f,                    // a sheet's title
        T_SUBHEAD=26/1.5f,                  // row titles
        T_BODY=24/1.5f,                     // body
        T_CAPTION=22/1.5f,                  // captions and notes
        T_LABEL=20/1.5f;                    // what a small number is
    /** Numbers: 96 large, 46 a page's figures, 28 compact. */
    static final float N_HERO=96/1.5f, N_STAT=46/1.5f, N_SMALL=28/1.5f;
    /** Corners in mockup px: large pictures, shelves of pictures, sheets, fields. */
    static final int R_PICTURE=36, R_SHELF=24, R_SHEET=48, R_FIELD=24, R_TILE=32;
    /**
     * START: the one thing to do next, in the colour of the person. PRIMARY: a page's own action in white, a sheet's answer in the
     * colour of the person. LIGHT: always white. SECONDARY: grey. GLASS: floats over a page. GHOST: words. DANGER: grey with red
     * words.
     */
    enum Style {PRIMARY, SECONDARY, GHOST, DANGER, LIGHT, START, GLASS}

    final Context context;
    private final float density;
    Ui(Context context){this.context=context;density=context.getResources().getDisplayMetrics().density;if(fonts==null)fonts=context.getApplicationContext();}

    static String riderName(String id){return Household.profiles().name(id);}
    /** A person's exact colour, for their rings and dots and for what is filled with it. Words, figures and thin bars: {@link #readable(int)}. */
    static int riderColor(String id){return Household.profiles().tint(id);}
    /** The same colour for words, figures and thin bars: lighter when it's too dark to read, on the black page or on another ground. */
    static int readable(int color){return readable(color,BG);}
    static int readable(int color,int ground){return RiderProfiles.readable(color,ground);}
    /** The colour of the person at the bike. It's on what comes next and on their own numbers, nowhere else. */
    int accent(){return riderColor(Household.current(context.getSharedPreferences("household",Context.MODE_PRIVATE)));}
    /** The words that can be read on a colour: a person may be lime. The Tonal, the iPhone and the gym's page draw the same line. */
    static int ink(int fill){
        return Color.alpha(fill)>200 && .299*Color.red(fill)+.587*Color.green(fill)+.114*Color.blue(fill)>165?BG:TEXT;
    }
    TextView riderLabel(String id,float size){
        TextView t=text(riderName(id),size,TEXT,SEMIBOLD);
        t.setSingleLine(true);t.setEllipsize(android.text.TextUtils.TruncateAt.END);
        t.setContentDescription(riderName(id));
        return t;
    }
    static int alpha(int color,float a){return (Math.round(a*255)<<24)|(color&0xffffff);}
    int dp(float v){return Math.round(v*density);}
    /** A length from the 1920×1080 mockups, in pixels on this screen. */
    int m(float mockupPx){return Math.round(mockupPx/1.5f*density);}
    /** A text size from the mockups, in sp. */
    static float sp(float mockupPx){return mockupPx/1.5f;}

    // ---- Formatting (every time and day in the home's zone, like the Board) ----
    static String clock(long ms){return RideText.time(ms);}
    static String kj(double joules){return String.format(Locale.US,joules>=100000?"%,.0f kJ":"%.1f kJ",joules/1000.0);}
    /** Formatters are costly to build and History formats several dates a row, so each thread keeps one per pattern. */
    private static final ThreadLocal<java.util.HashMap<String,java.text.SimpleDateFormat>> DATES=ThreadLocal.withInitial(java.util.HashMap::new);
    static String date(long ms,String pattern){
        java.util.HashMap<String,java.text.SimpleDateFormat> mine=DATES.get();java.text.SimpleDateFormat f=mine.get(pattern);
        if(f==null){f=new java.text.SimpleDateFormat(pattern,Locale.US);mine.put(pattern,f);}
        f.setTimeZone(java.util.TimeZone.getTimeZone(HomeTime.zone()));
        return f.format(new java.util.Date(ms));
    }
    /** Miles with Peloton's precision: hundredths under 100 mi. */
    static String miles(double meters){double mi=Math.max(0,meters)/RideEngine.METERS_PER_MILE;return String.format(Locale.US,mi>=999.95?"%,.0f":mi>=100?"%.1f":"%.2f",mi);}
    /** A class or show title without its bracketed tags ("[LIVE CLASS]") or a trailing date ("| 5.29"), for places with one line to spare. */
    static String tidyTitle(String t){
        if(t==null)return "";
        String s=t.replaceAll("\\s*\\|\\s*\\d{1,2}\\.\\d{1,2}\\s*$","").replaceAll("\\s*\\[[^\\]]*\\]\\s*"," ").replaceAll("\\s+-\\s+-\\s+"," - ").replaceAll("\\s+-\\s*$","").replaceAll("\\s{2,}"," ").trim();
        return s.isEmpty()?t:s;
    }
    /** Compact display title, including legacy entries in saved ride history. */
    static String cleanTitle(String t){
        String tidy=tidyTitle(t),s=tidy;
        String theme=themeFromTidy(tidy);
        if(!theme.isEmpty()){int at=s.lastIndexOf(" - ");if(at>0)s=s.substring(0,at);}
        s=s.replaceAll("\\s+-\\s+"," ").replaceAll("(?i)\\bw/\\s*","with ").replaceAll("\\s{2,}"," ").trim();
        s=s.replaceAll("(?i)^(.*\\bwith weights\\b.*?)\\s+with weights!?$","$1"); // "… with Weights with weights": once
        return s.isEmpty()?tidy:s;
    }
    /** The ride's theme when a tidy title ends in one in capitals ("… - GOODNESS" → "Goodness"), else "". */
    private static String themeFromTidy(String s){
        int at=s.lastIndexOf(" - ");if(at<0)return "";
        String tail=s.substring(at+3).trim();
        if(tail.length()<3 || !tail.equals(tail.toUpperCase(Locale.ROOT)) || !tail.matches(".*[A-Z].*") || s.substring(0,at).trim().matches("(?i)\\d+\\s*min(ute)?s?"))return "";
        StringBuilder b=new StringBuilder();
        for(String w:tail.toLowerCase(Locale.ROOT).split(" ")){if(w.isEmpty())continue;if(b.length()>0)b.append(' ');b.append(Character.toUpperCase(w.charAt(0))).append(w.substring(1));}
        return b.toString();
    }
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
    /** A gap in mockup pixels. */
    View space(float mockupPx){View v=new View(context);v.setLayoutParams(new LinearLayout.LayoutParams(m(mockupPx),m(mockupPx)));return v;}
    /** Horizontal spacer; 1px tall so it never inflates a row's height. */
    View fill(){View v=new View(context);v.setLayoutParams(new LinearLayout.LayoutParams(0,1,1));return v;}
    /** Wrap-content params, for children that must honour a parent's gravity (vertical stacks default to full width). */
    static LinearLayout.LayoutParams wrap(){return new LinearLayout.LayoutParams(-2,-2);}
    /** Puts a view at a place in the mockup (px from the top left of {@code p}; -2 for as large as it needs, -1 for all of it). */
    <T extends View> T at(FrameLayout p,T v,float x,float y,float w,float h){
        FrameLayout.LayoutParams at=new FrameLayout.LayoutParams(w<0?(int)w:m(w),h<0?(int)h:m(h));at.leftMargin=m(x);at.topMargin=m(y);p.addView(v,at);return v;
    }
    /** The same from the right edge: its right side ends {@code right} px from {@code p}'s. */
    <T extends View> T end(FrameLayout p,T v,float right,float y,float w,float h){
        FrameLayout.LayoutParams at=new FrameLayout.LayoutParams(w<0?(int)w:m(w),h<0?(int)h:m(h),Gravity.TOP|Gravity.END);at.rightMargin=m(right);at.topMargin=m(y);p.addView(v,at);return v;
    }
    /** A 1 px hairline across (between rows). */
    View divider(){View v=new View(context);v.setBackgroundColor(LINE);v.setLayoutParams(new LinearLayout.LayoutParams(-1,1));return v;}

    // ---- Surfaces ----
    GradientDrawable shape(int color,float radiusDp){GradientDrawable d=new GradientDrawable();d.setColor(color);d.setCornerRadius(dp(radiusDp));return d;}
    GradientDrawable outline(int fill,int stroke,float radiusDp){GradientDrawable d=shape(fill,radiusDp);d.setStroke(1,stroke);return d;}
    /** What floats over a page. */
    GradientDrawable glass(float radiusDp){return outline(GLASS,GLASS_EDGE,radiusDp);}
    /** The same where words pass under it: nothing of them shows through. */
    GradientDrawable note(float radiusDp){return outline(NOTE,GLASS_EDGE,radiusDp);}
    GradientDrawable oval(int color){GradientDrawable d=new GradientDrawable();d.setShape(GradientDrawable.OVAL);d.setColor(color);return d;}
    Drawable pressable(Drawable content,float radiusDp){return new RippleDrawable(ColorStateList.valueOf(0x33ffffff),content,shape(0xffffffff,radiusDp));}
    /** Whether a view stands on a sheet, where grey things are one step lighter. */
    static boolean onSheet(View v){for(ViewParent p=v.getParent();p!=null;p=p.getParent())if(p instanceof Sheet.Drag || p instanceof View && ((View)p).getTag(R.id.raised)!=null)return true;return false;}
    /** Marks a grey container that isn't a sheet (a side drawer, a card), so that what stands on it is lighter. */
    static <T extends View> T raised(T v){v.setTag(R.id.raised,true);return v;}
    /** Grey that's right wherever it lands: SURFACE on a page, RAISED on a sheet (known once the view is attached). */
    void grey(View v,GradientDrawable d){
        d.setColor(SURFACE);
        v.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener(){
            public void onViewAttachedToWindow(View x){d.setColor(onSheet(x)?RAISED:SURFACE);}
            public void onViewDetachedFromWindow(View x){}
        });
    }
    /** Makes any view a rippling, press-scaling touch target (the ripple is the only shape it ever shows). */
    <T extends View> T tappable(T v,float radiusDp,Runnable action){
        v.setForeground(new RippleDrawable(ColorStateList.valueOf(0x22ffffff),null,shape(0xffffffff,radiusDp)));
        v.setClickable(true);v.setFocusable(true);v.setOnClickListener(x->action.run());press(v,.985f);return v;
    }

    /**
     * Keeps doing {@code step} while a finger rests on {@code v}: − and +. A short tap stays the view's own click. Android doesn't
     * tell a view that's switched off, hidden or gone that the finger lifted, so the button itself is asked before every step.
     */
    void runOn(View v,Runnable step){
        Touch.Held held=new Touch.Held(step,()->v.isPressed() && v.isEnabled() && v.isAttachedToWindow() && v.isShown(),v::postDelayed);
        v.setOnLongClickListener(x->{held.begin();return true;});
        v.setOnTouchListener((x,e)->{int a=e.getActionMasked();if(a==MotionEvent.ACTION_UP || a==MotionEvent.ACTION_CANCEL)held.end();return false;});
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
    /**
     * Whether the processor draws this view, as it does the shell's pages on the bike ({@link #shellLayer}): each step of a fade there
     * would draw the whole section again, so a page and its bars are simply there.
     */
    static boolean soft(View v){
        while(v!=null && v.getLayerType()!=View.LAYER_TYPE_SOFTWARE)v=v.getParent() instanceof View?(View)v.getParent():null;
        return v!=null;
    }
    /** Fade-and-rise entrance. */
    void enter(View v,long delay){
        if(!motion() || soft(v))return;
        v.setAlpha(0f);v.setTranslationY(dp(12));
        v.animate().alpha(1f).translationY(0).setStartDelay(delay).setDuration(320).setInterpolator(EASE).start();
    }
    /** Staggered entrance for each child of a container. */
    void stagger(ViewGroup parent,long first,long step){for(int i=0;i<parent.getChildCount();i++)enter(parent.getChildAt(i),first+i*step);}
    /** Quick overshoot "pop" for toggles like favorites. */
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
            case MEDIUM:res=R.font.inter_medium;break;
            case SEMIBOLD:res=R.font.inter_semibold;break;
            case TITLE:res=R.font.inter_display_semibold;break;
            case BOLD:case NUMBER:res=R.font.inter_display_bold;break;
            default:res=R.font.inter_regular;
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
        if(context instanceof MainActivity && (softShell || android.os.Build.VERSION.SDK_INT==29 && "PLTN-TTR01".equals(android.os.Build.MODEL)))
            section.setLayerType(View.LAYER_TYPE_SOFTWARE,null);
    }
    /** QA: draws the shell in software on any device, as the bike does (no outline clipping, no shadows). */
    static boolean softShell;

    // ---- Type ----
    /** Words. Small bold is Inter SemiBold: the display cut is drawn for 30 px and more. Figures keep their place as they change. */
    TextView text(CharSequence s,float sp,int color,String family){
        float px=sp*1.5f;
        TextView t=new Words(context);t.setText(s);t.setTextSize(sp);t.setTextColor(color);
        t.setTypeface(face(px<30 && (BOLD.equals(family) || TITLE.equals(family))?SEMIBOLD:family));t.setIncludeFontPadding(false);
        t.setLetterSpacing(px>=30?-.018f:-.011f);
        t.setLineSpacing(m(px*.13f),1f);return t;
    }
    /** Figures of one width, so a running number stands still, wherever the words allow it ({@link RideText#evenFigures}). Taken away by hand, they stay away. */
    private static final class Words extends TextView {
        private boolean made,never;
        Words(Context c){super(c);made=true;}
        @Override public void setText(CharSequence s,BufferType type){
            super.setText(s,type);if(!made || never)return;
            String now=s==null || RideText.evenFigures(s)?"tnum":null;if(!java.util.Objects.equals(now,getFontFeatureSettings()))super.setFontFeatureSettings(now);
        }
        @Override public void setFontFeatureSettings(String s){never=s==null;super.setFontFeatureSettings(s);}
    }
    /** A page's own title: 60 px, heavy. */
    TextView pageTitle(CharSequence s){TextView t=text(s,T_PAGE,TEXT,BOLD);t.setFontFeatureSettings(null);t.setSingleLine(true);t.setAccessibilityHeading(true);return t;}
    /**
     * Takes a line under a field, right after it in {@code body}: what's wrong with what was typed, until it changes. (Android's own
     * white bubble would cover the sheet's answers.)
     */
    java.util.function.Consumer<String> wrong(LinearLayout body,EditText field){
        TextView line=text("",sp(23),WARN,MEDIUM);line.setFontFeatureSettings(null);line.setPadding(m(28),m(16),m(28),0);line.setGravity(field.getGravity()&Gravity.RELATIVE_HORIZONTAL_GRAVITY_MASK|Gravity.TOP);
        line.setVisibility(View.GONE);line.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);body.addView(line,new LinearLayout.LayoutParams(-1,-2));
        field.addTextChangedListener(new android.text.TextWatcher(){
            public void beforeTextChanged(CharSequence s,int start,int count,int after){}
            public void onTextChanged(CharSequence s,int start,int before,int count){line.setVisibility(View.GONE);}
            public void afterTextChanged(android.text.Editable e){}
        });
        return says->{line.setText(says);line.setVisibility(View.VISIBLE);};
    }
    /** A sheet's title: 38 px, heavy. */
    TextView title(CharSequence s){TextView t=text(s,T_TITLE,TEXT,BOLD);t.setFontFeatureSettings(null);t.setAccessibilityHeading(true);return t;}
    /** A section on a page: 36 px. With somewhere to go it's a button with a small arrow ({@link #heading(String,Runnable)}). */
    TextView heading(CharSequence s){TextView t=text(s,T_HEADING,TEXT,TITLE);t.setFontFeatureSettings(null);t.setSingleLine(true);t.setEllipsize(TextUtils.TruncateAt.END);t.setAccessibilityHeading(true);return t;}
    LinearLayout heading(String s,Runnable all){
        LinearLayout r=row();r.addView(heading(s));r.setContentDescription(s);
        if(all==null)return r;
        r.addView(space(6));r.addView(glyph(R.drawable.ic_chevron,TERTIARY,30));
        r.setPadding(0,m(8),m(12),m(8));return tappable(r,16,all);
    }
    TextView caption(CharSequence s){TextView t=text(s,T_CAPTION,TERTIARY,REGULAR);t.setLineSpacing(m(22*.18f),1f);return t;}
    /** A quiet line over or beside something larger. */
    TextView eyebrow(CharSequence s){TextView t=text(s,sp(23),TERTIARY,SEMIBOLD);t.setSingleLine(true);return t;}
    /** What a figure is. */
    TextView metricLabel(CharSequence s){TextView t=text(s,T_LABEL,TERTIARY,MEDIUM);t.setSingleLine(true);return t;}
    /** One line that shrinks (down to {@code minSp}) to fit its width instead of being cut off with "…". */
    static TextView fit(TextView t,int minSp){
        t.setMaxLines(1);t.setEllipsize(null);int max=Math.max(minSp+1,Math.round(t.getTextSize()/t.getResources().getDisplayMetrics().scaledDensity));
        t.setAutoSizeTextTypeUniformWithConfiguration(minSp,max,1,android.util.TypedValue.COMPLEX_UNIT_SP);return t;
    }
    /** Large figures, each as wide as the next so that a running number stands still. */
    TextView number(CharSequence s,float sp){TextView t=text(s,sp,TEXT,NUMBER);t.setLetterSpacing(-.02f);t.setLineSpacing(0,1f);return t;}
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
    /** An icon sized in mockup pixels. */
    ImageView glyph(int res,int color,float mockupPx){
        ImageView v=new ImageView(context);v.setImageDrawable(icon(res,color));v.setScaleType(ImageView.ScaleType.FIT_CENTER);
        v.setLayoutParams(new LinearLayout.LayoutParams(m(mockupPx),m(mockupPx)));v.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);return v;
    }
    /** An icon drawable at a size in mockup pixels, for compound drawables. */
    Drawable sized(int res,int color,float wPx,float hPx){Drawable d=icon(res,color);d.setBounds(0,0,m(wPx),m(hPx));return d;}

    // ---- Controls ----
    /** Pills, fully round. START is 80 px tall with 28 px words, the others 72 px with 25. Pass icon 0 for words only. */
    TextView button(String label,int icon,Style style,Runnable action){
        Pill b=new Pill(this,style);boolean ghost=style==Style.GHOST,start=style==Style.START;
        b.setText(label);b.setTextSize(sp(start?28:ghost?24:25));b.setTypeface(face(SEMIBOLD));b.setLetterSpacing(-.011f);b.setIncludeFontPadding(false);
        b.setGravity(Gravity.CENTER);b.setSingleLine(true);
        int h=m(start?80:72);
        b.setPadding(m(ghost?20:34),0,m(ghost?20:34),0);b.setMinHeight(h);b.setMinimumHeight(h);
        b.icon=icon;b.paint(false);
        b.setClickable(true);b.setFocusable(true);b.setOnClickListener(v->action.run());press(b,.97f);return b;
    }
    /**
     * A pill's words and glyph as one centred group, 12 px apart, however wide the pill is (a TextView alone pins its drawable to
     * the left edge and centres only the words). It takes its greys from where it stands: the page or a sheet.
     */
    static final class Pill extends TextView {
        private final Ui u;private Style style;private int minSide=-1,icon;private boolean centring,sheet;
        Pill(Ui u,Style style){super(u.context);this.u=u;this.style=style;}
        /** Another look for the same pill ("Pause" becomes "Resume"). */
        void style(Style next){if(next==style)return;style=next;paint(sheet);}
        /** The same look again, after the person at the bike or their colour changed. */
        void repaint(){paint(sheet);}
        private void paint(boolean onSheet){
            sheet=onSheet;int fill,words;
            switch(style){
                case START:fill=u.accent();words=ink(fill);break;
                case PRIMARY:fill=onSheet?u.accent():TEXT;words=onSheet?ink(fill):BG;break;
                case LIGHT:fill=TEXT;words=BG;break;
                case GHOST:fill=0;words=onSheet?TERTIARY:TEXT;break;
                case DANGER:fill=onSheet?RAISED:SURFACE;words=DANGER;break;
                default:fill=onSheet?RAISED:SURFACE;words=TEXT;
            }
            setTextColor(words);setBackground(u.pressable(style==Style.GLASS?u.note(200):u.shape(fill,200),200));glyph();
        }
        private void glyph(){
            setCompoundDrawablesRelative(icon==0?null:u.sized(icon,getCurrentTextColor(),26,26),null,null,null);setCompoundDrawablePadding(u.m(12));
        }
        @Override protected void onAttachedToWindow(){super.onAttachedToWindow();boolean now=onSheet(this);if(now!=sheet)paint(now);}
        @Override public void setPadding(int l,int t,int r,int b){if(!centring)minSide=Math.max(0,Math.min(l,r));super.setPadding(l,t,r,b);}
        @Override protected void onMeasure(int w,int h){
            super.onMeasure(w,h);
            Drawable d=getCompoundDrawablesRelative()[0];if(d==null || minSide<0)return;
            int content=Math.round(d.getBounds().width()+getCompoundDrawablePadding()+getPaint().measureText(getText().toString()))+2;
            int side=Math.max(minSide,(getMeasuredWidth()-content)/2);
            if(side!=getPaddingLeft() || side!=getPaddingRight()){centring=true;super.setPadding(side,getPaddingTop(),side,getPaddingBottom());centring=false;super.onMeasure(w,h);}
        }
    }
    /** Re-labels a pill made by {@link #button} (and its glyph), without rebuilding it. */
    void relabel(TextView b,String label,int icon){
        if(!label.contentEquals(b.getText()))b.setText(label);
        if(b instanceof Pill){Pill p=(Pill)b;if(p.icon!=icon){p.icon=icon;p.glyph();}}
        else b.setCompoundDrawablesRelative(icon==0?null:sized(icon,b.getCurrentTextColor(),26,26),null,null,null);
    }
    /** A quiet text action at the end of a section head ("Edit goal"). */
    TextView quietLink(String label,Runnable action){
        TextView t=text(label,sp(23),TERTIARY,SEMIBOLD);t.setPadding(m(14),m(16),m(14),m(16));t.setSingleLine(true);t.setContentDescription(label);tappable(t,24,action);return t;
    }
    static void enable(View v,boolean enabled){v.setEnabled(enabled);v.setAlpha(enabled?1f:.38f);}
    /** How much of {@code root} lies under the on-screen keyboard, in px: 0 where Android has made the window smaller, -1 without a keyboard. */
    int keyboard(View root){
        android.graphics.Rect r=new android.graphics.Rect();root.getWindowVisibleDisplayFrame(r);
        if(root.getRootView().getHeight()-r.bottom<=dp(200))return -1;
        int[] at=new int[2];root.getLocationOnScreen(at);return Math.max(0,at[1]+root.getHeight()-r.bottom);
    }
    /** A round button of glass with one mark, as on the Tonal. {@code sizePx} in mockup px. */
    ImageView round(int icon,String description,float sizePx,Runnable action){return iconButton(icon,description,Math.round(sizePx/1.5f),GLASS,TEXT,action);}
    /** The ride menu's button beside Start Ride and Pause, on the same ground as they are. */
    ImageView moreButton(String description,Runnable action){ImageView v=round(R.drawable.ic_expand_less,description,98,action);v.setBackground(pressable(note(200),200));return v;}
    /**
     * Icon-only control. With {@code fill} 0 it's the bare mark; otherwise a round button: glass over a page, grey on a sheet.
     * Always carries a spoken/automation label.
     */
    ImageView iconButton(int icon,String description,int sizeDp,int fill,int tint,Runnable action){
        ImageView v=new ImageView(context);v.setImageDrawable(icon(icon,tint));v.setScaleType(ImageView.ScaleType.FIT_CENTER);
        int pad=Math.round(dp(sizeDp)*(fill==0?.27f:sizeDp>=60?.3f:.25f));v.setPadding(pad,pad,pad,pad);
        GradientDrawable back=fill==0?shape(0,200):glass(200);v.setBackground(pressable(back,200));v.setContentDescription(description);
        if(fill!=0)v.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener(){
            public void onViewAttachedToWindow(View x){boolean on=onSheet(x);back.setColor(on?RAISED:GLASS);back.setStroke(on?0:1,GLASS_EDGE);}
            public void onViewDetachedFromWindow(View x){}
        });
        v.setLayoutParams(new LinearLayout.LayoutParams(dp(sizeDp),dp(sizeDp)));
        v.setClickable(true);v.setFocusable(true);v.setOnClickListener(x->action.run());press(v,.92f);return v;
    }
    /** One of a row to pick from: a grey pill, white when chosen. */
    TextView chip(String label,boolean selected,Runnable action){
        TextView c=text(label,sp(23),TEXT,MEDIUM);c.setGravity(Gravity.CENTER);c.setSingleLine(true);c.setPadding(m(26),0,m(26),0);
        c.setMinHeight(m(60));c.setMinimumHeight(m(60));
        GradientDrawable d=shape(SURFACE,200);c.setTag(R.id.chip_back,d);c.setBackground(pressable(d,200));
        c.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener(){
            public void onViewAttachedToWindow(View x){selectChip(c,c.isSelected());}
            public void onViewDetachedFromWindow(View x){}
        });
        selectChip(c,selected);
        c.setClickable(true);c.setFocusable(true);c.setOnClickListener(v->action.run());press(c,.96f);return c;
    }
    void selectChip(TextView chip,boolean selected){
        chip.setSelected(selected);chip.setTextColor(selected?BG:TEXT);
        Object back=chip.getTag(R.id.chip_back);if(back instanceof GradientDrawable)((GradientDrawable)back).setColor(selected?TEXT:onSheet(chip)?RAISED:SURFACE);
    }
    interface Choice {void chosen(int index);}
    /** One of a few, side by side in one track, each as wide as the widest. */
    LinearLayout segmented(String[] labels,int selected,Choice onChoose){
        LinearLayout track=row();GradientDrawable back=shape(SURFACE,200);track.setBackground(back);grey(track,back);
        int in=m(4),each=0;TextView[] parts=new TextView[labels.length];
        for(int i=0;i<labels.length;i++){
            final int index=i;boolean on=i==selected;
            TextView t=text(labels[i],sp(24),on?TEXT:TERTIARY,SEMIBOLD);t.setGravity(Gravity.CENTER);t.setSingleLine(true);t.setSelected(on);t.setContentDescription(labels[i]);
            each=Math.max(each,(int)Math.ceil(t.getPaint().measureText(labels[i]))+m(56));
            t.setTypeface(face(on?SEMIBOLD:MEDIUM));if(on)t.setBackground(shape(THUMB,200));
            tappable(t,200,()->onChoose.chosen(index));parts[i]=t;
        }
        track.setPadding(in,in,in,in);
        for(TextView t:parts)track.addView(t,new LinearLayout.LayoutParams(each,m(56)));
        return track;
    }
    /** Status in words: a dot of {@code bg} (or {@code fg} when bg is dark) and the words in it. */
    TextView badge(String label,int fg,int bg){
        int color=Color.alpha(bg)<40 || luminance(bg)<.12?fg:bg;
        if(luminance(color)<.12)color=SECONDARY;
        TextView b=text(label,sp(20),color,SEMIBOLD);b.setSingleLine(true);
        GradientDrawable d=oval(color);d.setSize(m(9),m(9));
        b.setCompoundDrawablesRelativeWithIntrinsicBounds(d,null,null,null);b.setCompoundDrawablePadding(m(10));b.setGravity(Gravity.CENTER_VERTICAL);
        return b;
    }
    private static double luminance(int c){return (0.2126*((c>>16)&255)+0.7152*((c>>8)&255)+0.0722*(c&255))/255.0;}
    /** "● Bike ready": a small dot and the words. */
    LinearLayout status(int color,String words){
        LinearLayout r=row();View d=dot(color,0);d.setLayoutParams(new LinearLayout.LayoutParams(m(9),m(9)));r.addView(d);r.addView(space(12));
        TextView t=text(words,sp(22),TERTIARY,MEDIUM);t.setSingleLine(true);r.addView(t);return r;
    }
    /**
     * A person: their picture in a circle, or their initials on their colour until there's a picture. Every avatar in the app comes
     * through here, so a new picture shows everywhere on the next redraw (see RiderPhotos.version()).
     */
    TextView avatar(String rider,int sizeDp){
        int px=dp(sizeDp),color=riderColor(rider);
        String name=riderName(rider);
        TextView a=text("",sizeDp*.42f,ink(color),TITLE);a.setGravity(Gravity.CENTER);a.setLayoutParams(new LinearLayout.LayoutParams(px,px));
        a.setContentDescription(name);
        Drawable photo=RiderPhotos.circle(context,rider,Math.max(1,px));
        if(photo!=null){a.setBackground(photo);return a;}
        initials(a,name,px);a.setBackground(oval(color));return a;
    }
    /** Somebody's initials for a circle {@code px} wide: 42 % of it high, as on every device of the gym, and smaller where two wide ones need it. */
    static void initials(TextView in,String name,int px){
        in.setText(RiderProfiles.initials(name));in.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX,px*.42f);
        float wide=in.getPaint().measureText(in.getText().toString()),room=px*.84f;
        if(wide>room)in.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX,px*.42f*room/wide);
    }
    View dot(int color,int sizeDp){
        View v=new View(context);GradientDrawable d=new GradientDrawable();d.setShape(GradientDrawable.OVAL);d.setColor(color);v.setBackground(d);
        v.setLayoutParams(new LinearLayout.LayoutParams(dp(sizeDp),dp(sizeDp)));return v;
    }
    /** A text field: a grey field with round corners. */
    EditText input(String hint){
        EditText e=new EditText(context);e.setHint(hint);e.setTextColor(TEXT);e.setHintTextColor(IDLE);e.setTextSize(sp(26));e.setSingleLine(true);
        e.setTypeface(face(MEDIUM));e.setLetterSpacing(-.011f);
        GradientDrawable back=shape(SURFACE,R_FIELD/1.5f);grey(e,back);
        e.setBackground(back);e.setPadding(m(28),0,m(28),0);e.setGravity(Gravity.CENTER_VERTICAL);e.setMinHeight(m(78));e.setMinimumHeight(m(78));return e;
    }
    /**
     * A list row: words on the left, a value, switch or arrow on the right, a hairline under it. Tappable when {@code action}
     * is set. Every row in every sheet is one of these.
     */
    LinearLayout listRow(CharSequence label,CharSequence detail,View end,Runnable action){
        LinearLayout r=row();r.setMinimumHeight(m(88));r.setPadding(0,m(16),0,m(16));
        LinearLayout words=column();
        TextView l=text(label,T_SUBHEAD,TEXT,MEDIUM);words.addView(l);
        if(detail!=null && detail.length()>0){words.addView(space(5));TextView d=text(detail,sp(22),TERTIARY,REGULAR);words.addView(d);}
        r.addView(words,new LinearLayout.LayoutParams(0,-2,1));
        if(end!=null){r.addView(space(24));r.addView(end);}
        else if(action!=null){r.addView(space(24));r.addView(glyph(R.drawable.ic_chevron,FAINT,28));}
        if(action!=null){r.setContentDescription(label);tappable(r,12,action);}
        return r;
    }
    /** A button at a row's end, as tall as every target during a ride. */
    TextView rowButton(String label,Runnable action){
        TextView b=button(label,0,Style.SECONDARY,action);b.setTextSize(sp(24));b.setMinHeight(m(84));b.setMinimumHeight(m(84));return b;
    }
    /** The value at a row's end, in grey. */
    TextView rowValue(CharSequence s){return text(s,sp(24),TERTIARY,REGULAR);}
    /** The end of a row to choose from on a sheet: a check on the chosen one, its empty place on the others (the arrow would say that they open something). */
    View chosen(boolean on){return on?glyph(R.drawable.ic_check,readable(accent(),SURFACE),32):space(32);}
    /** Rows with hairlines between them (none after the last). */
    void rows(LinearLayout into,View... items){for(int i=0;i<items.length;i++){if(i>0)into.addView(divider());into.addView(items[i]);}}

    /** The bar over a game: black with a hairline under it. */
    Drawable hudBackground(){
        LayerDrawable d=new LayerDrawable(new Drawable[]{shape(BG,0),shape(LINE,0)});d.setLayerHeight(1,1);d.setLayerGravity(1,Gravity.BOTTOM|Gravity.FILL_HORIZONTAL);return d;
    }
    /** Puts a small status dot of {@code color} before a TextView's words, keeping its other drawables. */
    void dotted(TextView t,int color){
        GradientDrawable d=oval(color);d.setSize(m(9),m(9));
        Drawable[] c=t.getCompoundDrawablesRelative();t.setCompoundDrawablesRelativeWithIntrinsicBounds(d,c[1],c[2],c[3]);t.setCompoundDrawablePadding(m(10));
    }
    /** Rounded horizontal meter with one or more coloured parts (fractions of the full width). Allocates nothing while drawing. */
    static final class Meter extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
        private float[] parts={0};private int[] colors={TEXT};private int track=RAISED;private float shown=1f;private boolean grown;
        Meter(Context c){super(c);}
        /** One part, in a colour that can be told from the empty bar. */
        Meter set(float fraction,int color){return segments(new float[]{fraction},new int[]{readable(color,RAISED)});}
        Meter segments(float[] fractions,int[] segmentColors){parts=fractions;colors=segmentColors;invalidate();return this;}
        /** Fills from empty the first time the meter appears. */
        @Override protected void onAttachedToWindow(){
            super.onAttachedToWindow();
            if(grown || !motion() || soft(this))return;grown=true;
            ValueAnimator a=ValueAnimator.ofFloat(0f,1f);a.setDuration(500);a.setStartDelay(120);a.setInterpolator(EASE);
            a.addUpdateListener(x->{shown=(float)x.getAnimatedValue();invalidate();});shown=0f;a.start();
        }
        Meter track(int color){track=color;invalidate();return this;}
        @Override protected void onDraw(Canvas canvas){
            float h=getHeight(),w=getWidth(),r=h/2f,gap=Math.max(3,h/2);
            paint.setColor(track);canvas.drawRoundRect(0,0,w,h,r,r,paint);
            float x=0;int last=-1;for(int i=0;i<parts.length;i++)if(parts[i]>0)last=i;
            for(int i=0;i<=last;i++){
                float width=Math.max(0,Math.min(1,parts[i]))*w*shown;if(width<=0)continue;
                float end=Math.min(w,x+width)-(i<last?gap:0);
                paint.setColor(colors[i]);canvas.drawRoundRect(x,0,Math.max(x+Math.min(h,width),end),h,r,r,paint);
                x+=width;
            }
        }
    }
    /** An 8 px meter. */
    Meter meter(){Meter m=new Meter(context);m.setLayoutParams(new LinearLayout.LayoutParams(-1,m(8)));return m;}
    /**
     * A picture that fills its frame with round corners, cropped around a point (fractions across and down). It paints through a
     * shader: the bike draws the shell in software, where clipping to an outline does nothing.
     */
    static class Picture extends ImageView {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG);private final Matrix crop=new Matrix();
        private float radius,fx=.5f,fy=.5f;private int ground=SURFACE,w,h;private Bitmap shown;private BitmapShader shader;
        Picture(Context c,float radiusPx){super(c);radius=radiusPx;setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);}
        Picture focus(float x,float y){fx=x;fy=y;shown=null;invalidate();return this;}
        /** What shows until the picture is there (0 for nothing). */
        Picture ground(int color){ground=color;invalidate();return this;}
        @Override protected void onDraw(Canvas c){
            Drawable d=getDrawable();Bitmap b=d instanceof BitmapDrawable?((BitmapDrawable)d).getBitmap():null;
            int vw=getWidth(),vh=getHeight();if(vw==0 || vh==0)return;
            if(b==null || b.isRecycled()){
                if(ground!=0){paint.setShader(null);paint.setColor(ground);c.drawRoundRect(0,0,vw,vh,radius,radius,paint);}
                if(d!=null)super.onDraw(c);return;
            }
            if(b!=shown || w!=vw || h!=vh){
                shown=b;w=vw;h=vh;float s=Math.max(vw/(float)b.getWidth(),vh/(float)b.getHeight());
                crop.setScale(s,s);crop.postTranslate((vw-b.getWidth()*s)*fx,(vh-b.getHeight()*s)*fy);
                shader=new BitmapShader(b,Shader.TileMode.CLAMP,Shader.TileMode.CLAMP);shader.setLocalMatrix(crop);
            }
            paint.setShader(shader);paint.setColor(0xff000000);paint.setAlpha(getImageAlpha());c.drawRoundRect(0,0,vw,vh,radius,radius,paint);
        }
    }

    /** Frame that can hold a fixed width:height ratio (0 keeps normal measuring). */
    static final class Ratio extends FrameLayout {
        float ratio;ImageView image;
        Ratio(Context c){super(c);}
        Ratio ratio(float value){ratio=value;requestLayout();return this;}
        @Override protected void onMeasure(int w,int h){
            if(ratio>0)h=MeasureSpec.makeMeasureSpec(Math.round(MeasureSpec.getSize(w)/ratio),MeasureSpec.EXACTLY);
            super.onMeasure(w,h);
        }
    }
    /**
     * Big numbers sit tight, as in the mockups (line-height 0.86–0.9): negative margins trim the font's ascent and descent down to
     * the digits, plus {@code padEm} of the size on each side. For a LinearLayout child; a row of them has its own baseline
     * alignment switched off ({@code setBaselineAligned(false)}), which would push them back down by the trimmed part.
     */
    static LinearLayout.LayoutParams tight(TextView t,float padEm,LinearLayout.LayoutParams p){
        Paint paint=new Paint();paint.setTypeface(t.getTypeface());paint.setTextSize(t.getTextSize());
        Paint.FontMetrics fm=paint.getFontMetrics();Rect r=new Rect();paint.getTextBounds("0",0,1,r);
        float pad=t.getTextSize()*padEm;
        p.topMargin=-Math.max(0,Math.round(-fm.ascent+r.top-pad));
        p.bottomMargin=-Math.max(0,Math.round(fm.descent-r.bottom-pad));
        return p;
    }
    /** A picture still to come (a class, a song): grey with a mark until it's there. */
    Ratio thumbnail(float radiusDp){
        Ratio f=new Ratio(context);
        f.setBackground(shape(SURFACE,radiusDp));
        ImageView mark=new ImageView(context);mark.setImageDrawable(icon(R.drawable.ic_classes,alpha(TEXT,.16f)));
        f.addView(mark,new FrameLayout.LayoutParams(dp(36),dp(36),Gravity.CENTER));
        f.image=new Picture(context,dp(radiusDp)).ground(0);
        f.addView(f.image,new FrameLayout.LayoutParams(-1,-1));
        return f;
    }

    // ---- Sheets: one style for every menu, panel and question ----
    /**
     * Every sheet floats over the dimmed page with 48 px corners. {@link #sheet} is a question or a short form in the middle of the
     * screen, its answers side by side under it. {@link #panel} is a larger one with a handle, near the bottom or (Control Center)
     * the top. Tapping beside it, Back, or a swipe closes it.
     */
    final class Sheet {
        final Dialog dialog;
        /** Where content goes: the padded page above the actions in a question sheet, the scrolling column in a panel. */
        LinearLayout body;final LinearLayout actions;
        /** The whole dialog, for what stays in reach beside the sheet; the sheet itself, what dims the page, its scroller and its edge. */
        final FrameLayout frame;Drag panel;View scrim;ScrollView scroll;int edge;private boolean closing;private Runnable afterClose;
        private int width;
        /** A question or a short form: title, message, body and answers. */
        Sheet(String title,CharSequence message){
            this(Gravity.CENTER,.94f);width=780;
            LinearLayout page=column();page.setPadding(m(60),m(52),m(60),m(40));body.addView(page,new LinearLayout.LayoutParams(-1,-2));
            TextView name=title(title);name.setGravity(Gravity.CENTER_HORIZONTAL);page.addView(name,lp(-1,-2));
            if(message!=null && message.length()>0){page.addView(space(18));TextView t=text(message,sp(25),0xffd1d1d6,REGULAR);t.setLineSpacing(m(25*.18f),1f);t.setGravity(Gravity.CENTER_HORIZONTAL);page.addView(t,lp(-1,-2));}
            LinearLayout content=column();page.addView(content,new LinearLayout.LayoutParams(-1,-2));
            actions.setGravity(Gravity.CENTER);LinearLayout.LayoutParams under=lp(-1,-2);under.topMargin=m(36);page.addView(actions,under);
            body=content;
        }
        /** An answer. The one that goes on ({@link Style#PRIMARY}) has the colour of the person, the others are grey. */
        Sheet action(String label,Style style,Runnable run,boolean dismiss){
            answer(label,style==Style.GHOST?Style.SECONDARY:style,()->{if(dismiss)dialog.dismiss();if(run!=null)run.run();},actions.getChildCount());return this;
        }
        /** An answer that stands first, apart from the usual ones (a destructive one in red). */
        Sheet leading(String label,Style style,Runnable run){
            answer(label,style==Style.DANGER?Style.DANGER:Style.SECONDARY,()->{dialog.dismiss();run.run();},0);return this;
        }
        private void answer(String label,Style style,Runnable run,int at){
            TextView b=button(label,0,style,run);b.setPadding(m(28),0,m(28),0);b.setMinHeight(m(84));b.setMinimumHeight(m(84)); // large enough for somebody who rides
            actions.addView(b,at,new LinearLayout.LayoutParams(0,m(84),1));
        }
        /** Answers share the width equally; the sheet grows when their words need more. */
        private void answers(){
            int n=actions.getChildCount(),widest=0;
            if(n==0){actions.setVisibility(View.GONE);return;}
            for(int i=0;i<n;i++){TextView b=(TextView)actions.getChildAt(i);widest=Math.max(widest,(int)Math.ceil(b.getPaint().measureText(b.getText().toString()))+m(56));}
            if(edge==Gravity.CENTER)width=Math.min(1760,Math.max(width,Math.round((widest*n+m(16)*(n-1))/(float)m(1))+121));
            for(int i=0;i<n;i++){
                LinearLayout.LayoutParams p=(LinearLayout.LayoutParams)actions.getChildAt(i).getLayoutParams();
                p.leftMargin=i==0?0:m(16);if(n==1){p.width=Math.max(widest,m(Math.min(560,width-120)));p.weight=0;}
            }
        }
        /** The page under it has hidden Android's bars, so the sheet doesn't bring them back. */
        private boolean barsAway(){
            return context instanceof MainActivity || context instanceof android.app.Activity
                && (((android.app.Activity)context).getWindow().getDecorView().getWindowSystemUiVisibility()&View.SYSTEM_UI_FLAG_HIDE_NAVIGATION)!=0;
        }
        /** {@code widthDp}: how wide a form with content should be. */
        Sheet show(int widthDp){if(body.getChildCount()>0)width=Math.max(width,Math.round(widthDp*1.5f));return show();}
        /** How wide, in mockup px. */
        Sheet wide(int px){width=px;return this;}
        private Context host(){return context;}
        Sheet show(){
            Window w=dialog.getWindow();
            if(w!=null && barsAway())Studio.fullScreen(w);
            answers();
            FrameLayout.LayoutParams p=(FrameLayout.LayoutParams)panel.getLayoutParams();int screen=context.getResources().getDisplayMetrics().widthPixels;p.width=Math.min(screen-m(48),m(width));
            android.app.Activity box=VideoBox.current();
            if(box!=null){
                android.graphics.Rect r=VideoBox.bounds(box);int x=BoxRoom.beside(screen,p.width,r.left,r.right,m(24));
                if(x>=0){p.gravity=p.gravity&Gravity.VERTICAL_GRAVITY_MASK|Gravity.LEFT;p.leftMargin=x;}
            }
            panel.setLayoutParams(p);
            dialog.show();
            if(w!=null)w.setLayout(-1,-1);
            showing.add(this);
            slideIn();return this;
        }
        /** A panel near the bottom ({@link Gravity#BOTTOM}) or the top edge, or in the middle, over the dimmed page. */
        Sheet(int edge,float maxFraction){
            this.edge=edge;boolean top=edge==Gravity.TOP,middle=edge==Gravity.CENTER;width=top?1760:1160;
            dialog=new Dialog(context,android.R.style.Theme_Material_NoActionBar){
                /** On its way out it has had its answer: a second tap does nothing, and doesn't reach the page under it either. */
                @Override public boolean dispatchTouchEvent(MotionEvent e){return closing || super.dispatchTouchEvent(e);}
                @Override public void dismiss(){
                    boolean now=!isShowing() || !motion() || (context instanceof android.app.Activity && ((android.app.Activity)context).isFinishing());
                    if(now){closing=true;gone();return;}
                    if(closing)return;closing=true;slideOut(this::gone);
                }
                private void gone(){
                    showing.remove(Sheet.this);
                    try{super.dismiss();}catch(RuntimeException ignored){} // the host may have finished while the panel slid away
                    Runnable after=afterClose;afterClose=null;if(after!=null)after.run();
                }
            };
            frame=new FrameLayout(context);
            scrim=new View(context);scrim.setBackgroundColor(DIM);scrim.setOnClickListener(v->dialog.dismiss());
            scrim.setContentDescription("Close");frame.addView(scrim,new FrameLayout.LayoutParams(-1,-1));
            panel=new Drag();panel.maxHeight=Math.round(context.getResources().getDisplayMetrics().heightPixels*maxFraction)-(middle?0:m(28));
            panel.setBackground(shape(SURFACE,R_SHEET/1.5f));panel.setClickable(true);clip(panel);
            View handle=new View(context);handle.setBackground(shape(THUMB,3));
            FrameLayout grip=new FrameLayout(context);grip.addView(handle,new FrameLayout.LayoutParams(m(52),m(5),Gravity.CENTER));
            scroll=new ScrollView(context);scroll.setVerticalScrollBarEnabled(false);scroll.setOverScrollMode(View.OVER_SCROLL_NEVER);
            body=column();scroll.addView(body);actions=row();
            if(edge==Gravity.BOTTOM)panel.addView(grip,lp(-1,m(36)));
            panel.addView(scroll,new LinearLayout.LayoutParams(-1,0,1));
            if(top)panel.addView(grip,lp(-1,m(36)));
            FrameLayout.LayoutParams at=new FrameLayout.LayoutParams(-1,-2,middle?Gravity.CENTER:Gravity.CENTER_HORIZONTAL|(top?Gravity.TOP:Gravity.BOTTOM));
            if(!middle)at.topMargin=at.bottomMargin=m(28);
            frame.addView(panel,at);
            dialog.setContentView(frame);
            Window w=dialog.getWindow();
            if(w!=null){w.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));w.setDimAmount(0f);w.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
                w.setWindowAnimations(0);w.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);}
        }
        /** Slides the panel away and runs {@code after} once it's gone (navigation waits, so the move reads as one gesture). */
        void close(Runnable after){if(!closing)afterClose=after;dialog.dismiss();}
        private float offscreen(){return edge==Gravity.CENTER?m(40):(edge==Gravity.TOP?-1:1)*(Math.max(panel.getHeight(),dp(200))+m(28));}
        private void slideIn(){
            if(!motion())return;
            scrim.setAlpha(0f);panel.setAlpha(0f);
            panel.getViewTreeObserver().addOnPreDrawListener(new ViewTreeObserver.OnPreDrawListener(){public boolean onPreDraw(){
                panel.getViewTreeObserver().removeOnPreDrawListener(this);
                panel.setTranslationY(offscreen());if(edge!=Gravity.CENTER)panel.setAlpha(1f);
                panel.animate().translationY(0).alpha(1f).setDuration(260).setInterpolator(EASE).start();
                scrim.animate().alpha(1f).setDuration(240).setInterpolator(EASE).start();return true;}});
        }
        private void slideOut(Runnable end){
            panel.animate().translationY(offscreen()).alpha(edge==Gravity.CENTER?0f:1f).setDuration(edge==Gravity.CENTER?160:220).setInterpolator(EASE).withEndAction(end).start();
            scrim.animate().alpha(0f).setDuration(edge==Gravity.CENTER?160:220).setInterpolator(EASE).start();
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
    /** Sheets on screen now, oldest first (main thread): the Mac's screen copy lays them over their window (UpdateLink). */
    private static final java.util.ArrayList<Sheet> showing=new java.util.ArrayList<>();
    static java.util.List<Sheet> showingSheets(){showing.removeIf(s->over(s.host()));return new java.util.ArrayList<>(showing);}
    /** The page under a sheet has gone without closing it: nobody can see that sheet any more. */
    private static boolean over(Context page){return page instanceof android.app.Activity && (((android.app.Activity)page).isFinishing() || ((android.app.Activity)page).isDestroyed());}
    /** The window in front: {@code a}'s newest sheet, or its page. None while that sheet slides out: it's still in front, and nobody means what's under it yet. */
    static Window top(android.app.Activity a){Window w=a.getWindow();for(Sheet s:showing)if(s.host()==a)w=s.closing?null:s.dialog.getWindow();return w;}
    /** The app's own few words over whatever is in front ({@code a}'s newest sheet or its page), gone after some seconds. The shell has {@link MainActivity#notice} for its pages. */
    void note(android.app.Activity a,String words){
        FrameLayout on=a.findViewById(android.R.id.content);for(Sheet s:showing)if(s.host()==a && !s.closing)on=s.frame;
        View old=on.findViewWithTag("note");if(old!=null)on.removeView(old);
        TextView t=text(words,T_BODY,TEXT,SEMIBOLD);t.setTag("note");t.setBackground(note(200));t.setPadding(m(34),m(22),m(34),m(22));t.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-2,-2,Gravity.BOTTOM|Gravity.CENTER_HORIZONTAL);p.bottomMargin=m(200);on.addView(t,p); // clear of a deck
        if(motion()){t.setAlpha(0f);t.setTranslationY(m(30));t.animate().alpha(1f).translationY(0).setInterpolator(EASE).setDuration(220).start();}
        FrameLayout from=on;t.postDelayed(()->from.removeView(t),4000);
    }
    /** A question or short form as a bottom sheet: add content to {@code body}, then actions, then show. */
    Sheet sheet(String title,CharSequence message){return new Sheet(title,message);}
    /** A pull-up (edge {@link Gravity#BOTTOM}) or pull-down ({@link Gravity#TOP}) panel; call {@code show()} once {@code body} is filled. */
    Sheet panel(int edge,float maxFraction){return new Sheet(edge,maxFraction);}
    /** A panel's head: the 44 px title (and a line under it), with an optional view at the end. */
    LinearLayout sheetHead(String title,CharSequence note,View end){
        LinearLayout h=row();LinearLayout t=column();TextView name=title(title);name.setTextSize(sp(44));t.addView(name);
        if(note!=null && note.length()>0){t.addView(space(6));t.addView(text(note,sp(22),TERTIARY,MEDIUM));}
        h.addView(t,weight(1));if(end!=null)h.addView(end);return h;
    }

    /** Progress ring: an earlier part, then a newer part (saved minutes this week, then this ride's), on a quiet track. */
    static final class Ring extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private final RectF oval=new RectF();
        private final float stroke;private float base,extra;private int color=BLUE;
        Ring(Context c,float strokePx){super(c);stroke=strokePx;paint.setStyle(Paint.Style.STROKE);paint.setStrokeCap(Paint.Cap.ROUND);}
        /** In a person's exact colour. */
        Ring set(float earlier,float newer,int ringColor){
            if(earlier==base && newer==extra && ringColor==color)return this;
            base=Math.max(0,Math.min(1,earlier));extra=Math.max(0,Math.min(1-base,newer));color=ringColor;invalidate();return this;
        }
        @Override protected void onDraw(Canvas c){
            float s=stroke/2f;oval.set(s,s,getWidth()-s,getHeight()-s);paint.setStrokeWidth(stroke);paint.setColor(RAISED);c.drawArc(oval,0,360,false,paint);
            if(base+extra>0)arc(c,oval,-90,Math.max(1,(base+extra)*360),color,stroke,paint);
        }
    }
    /** Part of a ring in a person's exact colour: one too dark to be told from the empty ring stays what it is and gets a thin lighter edge. */
    static void arc(Canvas c,RectF oval,float from,float sweep,int color,float stroke,Paint paint){
        int edge=readable(color,RAISED);float thin=edge==color?0:2*Math.max(1.5f,stroke*.08f);
        if(thin>0){paint.setStrokeWidth(stroke);paint.setColor(edge);c.drawArc(oval,from,sweep,false,paint);}
        paint.setStrokeWidth(stroke-thin);paint.setColor(color);c.drawArc(oval,from,sweep,false,paint);paint.setStrokeWidth(stroke);
    }

    /** On/off switch, on in the colour of the person; the row around it is the touch target. */
    View toggle(boolean on){
        int mine=accent();FrameLayout t=new FrameLayout(context);t.setBackground(shape(on?mine:THUMB,200));
        View knob=new View(context);knob.setBackground(oval(on?ink(mine):TEXT));
        t.addView(knob,new FrameLayout.LayoutParams(m(46),m(46),Gravity.CENTER_VERTICAL|(on?Gravity.END:Gravity.START)));t.setPadding(m(4),0,m(4),0);
        t.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);t.setLayoutParams(new LinearLayout.LayoutParams(m(92),m(54)));return t;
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
