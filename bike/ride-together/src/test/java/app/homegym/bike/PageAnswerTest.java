package app.homegym.bike;

import static org.junit.Assert.*;
import java.util.ArrayList;
import java.util.List;
import org.junit.Test;

public final class PageAnswerTest {
    /** As the web engine's own prompt: a second answer throws, whatever it is. */
    private static final class Prompt {
        private boolean answered;
        String confirm(String with){return once(with);}
        String dismiss(){return once("dismissed");}
        private String once(String answer){if(answered)throw new IllegalStateException("Cannot confirm/dismiss a Prompt twice.");answered=true;return answer;}
    }
    private final List<String> heard=new ArrayList<>();
    private final Prompt prompt=new Prompt();
    private final PageAnswer<String> answer=new PageAnswer<>(heard::add);

    @Test public void theSheetClosingAfterOkAsksThePromptNothingMore(){
        answer.give(()->prompt.confirm("OK"));
        answer.give(prompt::dismiss); // the sheet has closed
        assertEquals(List.of("OK"),heard);
    }
    @Test public void aSheetClosedWithoutAButtonDismissesTheQuestion(){
        answer.give(prompt::dismiss);
        assertEquals(List.of("dismissed"),heard);
    }
    @Test public void aSecondTapChangesNothing(){
        answer.give(()->prompt.confirm("Cancel"));
        answer.give(()->prompt.confirm("OK"));
        assertEquals(List.of("Cancel"),heard);
    }
}
