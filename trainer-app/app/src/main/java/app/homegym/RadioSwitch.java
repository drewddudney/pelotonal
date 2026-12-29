package app.homegym;

/** Turns the tablet's Bluetooth on or off, or off and on again. Android takes a few seconds for each and answers by the state
 *  alone. The handles, the bar and the arms do not hang on it: they belong to the motor board's own Bluetooth.
 *  On the thread of HeadsetDesk only. */
final class RadioSwitch {
    static final int WAIT_MS=15000,AGAIN_MS=4000;
    static final String NOT_ON="Android could not turn Bluetooth on. Try again, or restart the trainer.",
            NOT_OFF="Android did not turn Bluetooth off. Try again, or restart the trainer.";
    private final HeadsetPort port;
    private long since=-1,asked;                           // since: when this step began, -1 = nothing to do
    private boolean on,back;                               // on: what this step wants. back: and then on again

    RadioSwitch(HeadsetPort port){this.port=port;}
    boolean busy(){return since>=0;}
    void turn(boolean to,long now){step(to,now);back=false;}
    void restart(long now) {
        boolean off=port.radio()==HeadsetPort.Radio.OFF;
        step(off,now);back=!off;
    }
    private void step(boolean to,long now) {
        on=to;since=asked=now;
        if(to)port.turnOn();else port.turnOff();
    }
    /** What went wrong in the end, or "". */
    String tick(long now) {
        if(since<0)return "";
        HeadsetPort.Radio r=port.radio();
        if(r==(on?HeadsetPort.Radio.ON:HeadsetPort.Radio.OFF)) {
            since=-1;
            if(back){back=false;step(true,now);}
        } else if(now-since>=WAIT_MS) {
            since=-1;back=false;
            return on?NOT_ON:NOT_OFF;
        } else if(on && r==HeadsetPort.Radio.OFF && now-asked>=AGAIN_MS){asked=now;port.turnOn();}      // it may refuse right after it went off
        return "";
    }
}
