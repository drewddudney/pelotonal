package app.homegym.bike;

import java.util.*;

/**
 * The app's own small JSON reader and writer: pure Java (no Android, no org.json), so the rules that read stored JSON
 * (EventRules, PhotoRecords, RideTrace, ChallengeRules' shared fixture) are unit-tested on the JVM.
 */
final class Json {
    private Json(){}
    /** Deepest nesting parse accepts. */
    static final int MAX_DEPTH=32;
    /** Largest whole number a double carries exactly (2^53). */
    static final long MAX_WHOLE=1L<<53;
    /** Parses one JSON value: Map (LinkedHashMap), List, String, Long (whole numbers), Double, Boolean or null. */
    static Object parse(String text){
        if(text==null)throw new IllegalArgumentException("no text");
        Parser p=new Parser(text);Object v=p.value(0);p.ws();
        if(p.i!=text.length())throw new IllegalArgumentException("unexpected text at "+p.i);
        return v;
    }
    private static final class Parser {
        final String s;int i;
        Parser(String s){this.s=s;}
        IllegalArgumentException fail(String what){return new IllegalArgumentException(what+" at "+i);}
        void ws(){while(i<s.length()){char c=s.charAt(i);if(c==' '||c=='\t'||c=='\n'||c=='\r')i++;else break;}}
        Object value(int depth){
            ws();if(i>=s.length())throw fail("unexpected end");
            char c=s.charAt(i);
            if(c=='{')return object(depth+1);
            if(c=='[')return array(depth+1);
            if(c=='"')return string();
            if(c=='-'||(c>='0'&&c<='9'))return number();
            if(s.startsWith("true",i)){i+=4;return Boolean.TRUE;}
            if(s.startsWith("false",i)){i+=5;return Boolean.FALSE;}
            if(s.startsWith("null",i)){i+=4;return null;}
            throw fail("unexpected character");
        }
        Map<String,Object> object(int depth){
            if(depth>MAX_DEPTH)throw fail("nested too deeply");
            i++;LinkedHashMap<String,Object> m=new LinkedHashMap<>();ws();
            if(i<s.length()&&s.charAt(i)=='}'){i++;return m;}
            while(true){
                ws();if(i>=s.length()||s.charAt(i)!='"')throw fail("expected a key");
                String k=string();ws();
                if(i>=s.length()||s.charAt(i)!=':')throw fail("expected ':'");
                i++;Object v=value(depth);
                if(m.containsKey(k))throw fail("duplicate key \""+k+"\"");
                m.put(k,v);ws();
                if(i>=s.length())throw fail("unexpected end");
                char c=s.charAt(i++);
                if(c=='}')return m;
                if(c!=',')throw fail("expected ',' or '}'");
            }
        }
        List<Object> array(int depth){
            if(depth>MAX_DEPTH)throw fail("nested too deeply");
            i++;ArrayList<Object> a=new ArrayList<>();ws();
            if(i<s.length()&&s.charAt(i)==']'){i++;return a;}
            while(true){
                a.add(value(depth));ws();
                if(i>=s.length())throw fail("unexpected end");
                char c=s.charAt(i++);
                if(c==']')return a;
                if(c!=',')throw fail("expected ',' or ']'");
            }
        }
        String string(){
            // Most keys, IDs and diagnostics have no escapes. Slice those strings once
            // and only allocate a builder when there's actually something to decode.
            int start=++i;
            StringBuilder b=null;
            while(true){
                if(i>=s.length())throw fail("unterminated string");
                char c=s.charAt(i++);
                if(c=='"')return b==null?s.substring(start,i-1):b.append(s,start,i-1).toString();
                if(c<0x20)throw fail("control character in string");
                if(c!='\\')continue;
                if(b==null)b=new StringBuilder();
                b.append(s,start,i-1);
                if(i>=s.length())throw fail("unterminated escape");
                char e=s.charAt(i++);
                switch(e){
                    case '"':b.append('"');break;
                    case '\\':b.append('\\');break;
                    case '/':b.append('/');break;
                    case 'b':b.append('\b');break;
                    case 'f':b.append('\f');break;
                    case 'n':b.append('\n');break;
                    case 'r':b.append('\r');break;
                    case 't':b.append('\t');break;
                    case 'u':
                        if(i+4>s.length())throw fail("short \\u escape");
                        int code=0;
                        for(int k=0;k<4;k++){char h=s.charAt(i++);int d=h>='0'&&h<='9'?h-'0':h>='a'&&h<='f'?h-'a'+10:h>='A'&&h<='F'?h-'A'+10:-1;if(d<0)throw fail("bad \\u escape");code=code*16+d;}
                        b.append((char)code);break;
                    default:throw fail("bad escape");
                }
                start=i;
            }
        }
        private boolean digit() {
            return i < s.length() && s.charAt(i) >= '0' && s.charAt(i) <= '9';
        }

        private boolean take(char c) {
            if (i >= s.length() || s.charAt(i) != c) return false;
            i++;
            return true;
        }

        Object number() {
            int start = i;
            boolean negative = take('-');
            int digits = i;
            if (!digit()) throw fail("bad number");

            // Chart deltas are mostly one or two digits. Read up to 18 digits directly,
            // which always fit in a long. Leave the signed limits to Long.parseLong.
            long magnitude = 0;
            if (!take('0')) {
                while (digit() && i - digits < 18) {
                    magnitude = magnitude * 10 + (s.charAt(i++) - '0');
                }
                while (digit()) i++;
            }
            int length = i - digits;
            boolean fraction = take('.');
            if (fraction) {
                if (!digit()) throw fail("bad fraction");
                while (digit()) i++;
            }
            boolean exponent = take('e') || take('E');
            if (exponent) {
                if (!take('+')) take('-');
                if (!digit()) throw fail("bad exponent");
                while (digit()) i++;
            }

            if (!fraction && !exponent) {
                if (length <= 18) return negative ? -magnitude : magnitude;
                try {
                    return Long.parseLong(s.substring(start, i));
                } catch (NumberFormatException overflow) {
                    // Larger whole numbers have always been read as doubles.
                }
            }
            double value = Double.parseDouble(s.substring(start, i));
            if (!Double.isFinite(value)) throw fail("number out of range");
            return value;
        }
    }
    /** Writes Maps, Lists, Strings, numbers, Booleans and null as JSON. Non-finite numbers become null. */
    static String stringify(Object value){StringBuilder b=new StringBuilder();write(b,value);return b.toString();}
    private static void write(StringBuilder b,Object v){
        if(v==null)b.append("null");
        else if(v instanceof String)quote(b,(String)v);
        else if(v instanceof Boolean)b.append(v.toString());
        else if(v instanceof Long||v instanceof Integer||v instanceof Short||v instanceof Byte)b.append(v.toString());
        else if(v instanceof Number){double d=((Number)v).doubleValue();b.append(Double.isFinite(d)?Double.toString(d):"null");}
        else if(v instanceof Map){
            b.append('{');boolean first=true;
            for(Map.Entry<?,?> e:((Map<?,?>)v).entrySet()){if(!first)b.append(',');first=false;quote(b,String.valueOf(e.getKey()));b.append(':');write(b,e.getValue());}
            b.append('}');
        }
        else if(v instanceof Collection){
            b.append('[');boolean first=true;
            for(Object o:(Collection<?>)v){if(!first)b.append(',');first=false;write(b,o);}
            b.append(']');
        }
        else throw new IllegalArgumentException("not JSON: "+v.getClass().getSimpleName());
    }
    private static void quote(StringBuilder b,String s){
        b.append('"');
        for(int k=0;k<s.length();k++){
            char c=s.charAt(k);
            switch(c){
                case '"':b.append("\\\"");break;
                case '\\':b.append("\\\\");break;
                case '\n':b.append("\\n");break;
                case '\r':b.append("\\r");break;
                case '\t':b.append("\\t");break;
                case '\b':b.append("\\b");break;
                case '\f':b.append("\\f");break;
                default:
                    if(c<0x20||c==' '||c==' ')b.append(String.format(Locale.US,"\\u%04x",(int)c));
                    else b.append(c);
            }
        }
        b.append('"');
    }
    /** A whole number from JSON (412.0 counts as 412), or null. */
    static Long whole(Object v){
        if(v instanceof Long||v instanceof Integer)return ((Number)v).longValue();
        if(v instanceof Double){double d=(Double)v;if(Double.isFinite(d)&&d==Math.rint(d)&&Math.abs(d)<=MAX_WHOLE)return (long)d;}
        return null;
    }
}
