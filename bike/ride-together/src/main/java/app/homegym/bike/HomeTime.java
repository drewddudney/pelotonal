package app.homegym.bike;

import java.time.*;

/** Which day, week and month a moment belongs to: the home's own time zone where its server or its seed names one, else this bike's. */
final class HomeTime {
    private HomeTime(){}
    private static volatile ZoneId home;

    static ZoneId zone(){ZoneId z=home;return z==null?ZoneId.systemDefault():z;}
    /** Null, empty or unknown: this bike's own zone. */
    static void use(String id){home=parse(id);}
    static ZoneId parse(String id){
        if(id==null || id.isEmpty())return null;
        try{return ZoneId.of(id);}catch(DateTimeException unknown){return null;}
    }

    static ZonedDateTime at(long at){return Instant.ofEpochMilli(at).atZone(zone());}
    static LocalDate day(long at){return at(at).toLocalDate();}
    static YearMonth month(long at){return YearMonth.from(day(at));}
    static long start(LocalDate day){return day.atStartOfDay(zone()).toInstant().toEpochMilli();}
    static long start(YearMonth month){return start(month.atDay(1));}
}
