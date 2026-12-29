package app.homegym.bike;

import java.util.function.Consumer;
import java.util.function.Supplier;

/**
 * The answer to a web page's question, given once: whichever comes first of a button or the sheet closing. The engine's prompt
 * throws when it is asked for a second answer (a tap on OK used to close the app that way), so the later one is never made.
 */
final class PageAnswer<T> {
    private final Consumer<T> page;private boolean given;
    PageAnswer(Consumer<T> page){this.page=page;}
    void give(Supplier<T> answer){if(given)return;given=true;page.accept(answer.get());}
}
