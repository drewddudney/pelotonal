package app.homegym.bike;

/** Room beside what lies over the app: the video box, which floats above everything, sheets too, and may be dragged anywhere, and a side panel. Pure Java, in px. */
final class BoxRoom {
    private BoxRoom(){}
    /**
     * Where the left edge of a sheet belongs that would stand in the middle of the screen: beside the box, so that nothing on it lies
     * out of reach, at the side that has the room. -1 when it can stay in the middle: the box isn't in its way, or there's no room.
     */
    static int beside(int screen,int wide,int boxLeft,int boxRight,int gap){
        int middle=(screen-wide)/2;
        if(boxRight<=boxLeft || boxRight+gap<=middle || boxLeft-gap>=middle+wide)return -1;
        if(boxLeft-gap-wide>=gap)return boxLeft-gap-wide;
        return boxRight+gap+wide+gap<=screen?boxRight+gap:-1;
    }
    /**
     * Where the left edge of something belongs that stands in a row above the ride's figures: at the right end, or else at the left end,
     * or else beside what's in its way. {@code taken}: the left and right edges of whatever lies over that row, in pairs; {@code edge}: the
     * page's own margin. When nothing is free it stays at the right end.
     */
    static int spot(int screen,int wide,int edge,int gap,int... taken){
        int right=screen-edge-wide;
        if(free(right,wide,gap,taken))return right;
        if(free(edge,wide,gap,taken))return edge;
        for(int i=0;i<taken.length;i+=2)for(int x:new int[]{taken[i+1]+gap,taken[i]-gap-wide})if(x>edge && x<right && free(x,wide,gap,taken))return x;
        return right;
    }
    private static boolean free(int x,int wide,int gap,int[] taken){
        for(int i=0;i<taken.length;i+=2)if(taken[i+1]>taken[i] && x+wide+gap>taken[i] && x<taken[i+1]+gap)return false;
        return true;
    }
}
