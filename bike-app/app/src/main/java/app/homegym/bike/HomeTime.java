package app.homegym.bike;

import java.time.*;

/** Which day, week and month a moment belongs to: the home server's time zone when it names one, else this bike's own. */
final class HomeTime {
    private HomeTime(){}
    private static volatile ZoneId server;

    static ZoneId zone(){ZoneId z=server;return z==null?ZoneId.systemDefault():z;}
    /** Null, empty or unknown: this bike's own zone. */
    static void use(String id){server=parse(id);}
    static ZoneId parse(String id){
        if(id==null || id.isEmpty())return null;
        try{return ZoneId.of(id);}catch(DateTimeException unknown){return null;}
    }

    static LocalDate day(long at){return Instant.ofEpochMilli(at).atZone(zone()).toLocalDate();}
    static YearMonth month(long at){return YearMonth.from(day(at));}
    static long start(LocalDate day){return day.atStartOfDay(zone()).toInstant().toEpochMilli();}
}
