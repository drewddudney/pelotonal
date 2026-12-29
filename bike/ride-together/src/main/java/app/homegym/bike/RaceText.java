package app.homegym.bike;

import java.util.Locale;

/**
 * The race's scores as every page shows them. Points always have two decimals: a figure that grows during a ride keeps its length, and
 * two of them stand evenly under each other. Calories and rides are whole, miles and times as everywhere else. It is only about showing them: what counts
 * and what is stored stays with ZoneScore and Leaderboard.
 */
final class RaceText {
    private RaceText(){}

    /** The month's race by name, on the Board and beside a ride: "December Race". Who isn't in it has only their distance. */
    static String title(boolean racing,long now){return Ui.date(now,"MMMM")+(racing?" Race":" Distance");}
    /** Hundredths of a point: "0.75", "206.50", "1,034.87". */
    static String points(long hundredths){
        long h=Math.max(0,hundredths),whole=h/100,part=h%100;
        return (whole<1000?Long.toString(whole):String.format(Locale.US,"%,d",whole))+(part<10?".0":".")+part;
    }
    /** A score, or a difference between two, in the race's measure: "206.50", "7,431", "40.27". */
    static String figure(Leaderboard.Metric metric,long score){return metric==Leaderboard.Metric.POINTS?points(score):metric.figure(score);}
    /** The same with its unit: "206.50 pts", "7,431 cal", "40.27 mi", "12 h 8 min", "1 ride". */
    static String words(Leaderboard.Metric metric,long score){return metric.with(figure(metric,score),score);}
}
