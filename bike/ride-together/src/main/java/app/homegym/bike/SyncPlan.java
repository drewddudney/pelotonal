package app.homegym.bike;

import java.util.*;

/**
 * Reconciles ride IDs with iCloud. A deletion (tombstone) anywhere wins everywhere.
 * CloudSync separately checks matching rides for recovered zones or explicit estimates.
 */
final class SyncPlan {
    final TreeSet<String> addFromCloud=new TreeSet<>(),removeLocally=new TreeSet<>(),upload=new TreeSet<>(),uploadDeletions=new TreeSet<>();
    /** Linked rides present on both sides, excluding every deletion. */
    final Set<String> shared=new HashSet<>();
    /**
     * @param cloud ride ID → true when the cloud copy is a deletion marker
     * @param localOnly IDs owned by unlinked profiles. Neither uploads nor remote changes apply to them.
     */
    static SyncPlan plan(Set<String> local,Set<String> tombstones,Map<String,Boolean> cloud,Set<String> localOnly){
        SyncPlan p=new SyncPlan();
        for(Map.Entry<String,Boolean> e:cloud.entrySet()){
            String id=e.getKey();boolean deleted=e.getValue();
            if(localOnly.contains(id))continue;
            if(deleted){if(local.contains(id))p.removeLocally.add(id);}
            else if(tombstones.contains(id))p.uploadDeletions.add(id);
            else if(!local.contains(id))p.addFromCloud.add(id);
            else p.shared.add(id);
        }
        for(String id:local){
            if(localOnly.contains(id))continue;
            if(tombstones.contains(id))p.removeLocally.add(id);
            else if(!cloud.containsKey(id))p.upload.add(id);
        }
        return p;
    }
    boolean changesLocal(){return !addFromCloud.isEmpty() || !removeLocally.isEmpty();}
}
