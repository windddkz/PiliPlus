"""Exercise production slot selection with retained and prepared-media ownership."""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
source = (root/'android/app/src/main/java/com/example/piliplus/official/OfficialPlaybackCoordinator.java').read_text()
def method(signature):
    start=source.index(signature); opening=source.index('{',start); end=opening+1; depth=1
    while depth:
        depth+=(source[end]=='{')-(source[end]=='}');end+=1
    return source[start:end]
methods='\n'.join(method(s) for s in ['    private CompletableFuture<Void> prepareListEntry(', '    private int preloadOwnerIndex(', '    private CompletableFuture<Bundle> preloadGate(', '    private boolean sameSource(', '    private CompletableFuture<Slot> select(', '    private CompletableFuture<Slot> freeSlot()', '    private CompletableFuture<Slot> freeSlot(Slot reuseIfEvicted,', '    private CompletableFuture<Void> syncScope(']+(['    private CompletableFuture<Slot> selectPreloadOwner('] if '    private CompletableFuture<Slot> selectPreloadOwner(' in source else []))
methods+='\n'+'\n'.join(method(sig) for sig in ['    private int adjacentPreloadOwner(', '    private int distinctVisibleOwner(', '    private String nextVisibleCandidate(', '    private boolean holdsPreloadPosition(', '    private void rememberSource(', '    private void rememberPlaybackWindow(', '    private int playbackPriority(', '    private Slot evictionSlot('] if sig in source)
fixture=r'''
import java.util.*;
import java.util.concurrent.*;
public class Check {
 static class Bundle extends HashMap<String,Object>{Bundle(){}Bundle(Bundle b){super(b);}String getString(String k){return (String)get(k);}long getLong(String k,long d){return containsKey(k)?(Long)get(k):d;}long getLong(String k){return getLong(k,0);}boolean getBoolean(String k){return Boolean.TRUE.equals(get(k));}void putBoolean(String k,boolean v){put(k,v);}int getInt(String k){return (int)getOrDefault(k,0);}void putLong(String k,long v){put(k,v);}void putInt(String k,int v){put(k,v);}void putString(String k,String v){put(k,v);}@SuppressWarnings("unchecked") ArrayList<String> getStringArrayList(String k){return (ArrayList<String>)get(k);}}
 Slot reused;
 class Slot {CompletableFuture<Void> ready=CompletableFuture.completedFuture(null);Bundle gate,availability;int index;long epoch,exitPosition,touched;CompletableFuture<Void> gone=new CompletableFuture<>();boolean retired,retained=true;Bundle source=new Bundle(),checkpoint=new Bundle();CompletableFuture<Bundle> stable=CompletableFuture.completedFuture(checkpoint),probe=new CompletableFuture<>();CompletableFuture<Bundle> call(String op,Bundle data){if(op.equals("preloadPlayback")){gate=data;return CompletableFuture.completedFuture(data);}availability=data;probes++;return probe;}}
 Map<String,Bundle> listPreloads=new LinkedHashMap<>();String scope,nextListCandidate;int visibleCount;Bundle preloadControl;int slotCount=3;Slot active;Map<String,String> preloadCandidates=new HashMap<>();List<String> playbackCandidates=Collections.emptyList();Map<String,Integer> preloadOwners=new LinkedHashMap<>();long nextPreloadTurn;int nextPreloadOwner,preloadTurn,gateParallelism=4;boolean gateAllowed=true,opening;Slot[] slots=new Slot[4];int releases,allocations,probes;boolean releaseFails;
 void trace(String s){}
 Slot slot(int index){allocations++;Slot fresh=new Slot();fresh.index=index;fresh.source=null;slots[index]=fresh;return fresh;}static <T> CompletableFuture<T> failed(String reason){return CompletableFuture.failedFuture(new IllegalStateException(reason));}
 CompletableFuture<Void> retire(Slot s){s.retired=true;return CompletableFuture.completedFuture(null);}
 CompletableFuture<Void> release(Slot s){releases++;if(releaseFails)return CompletableFuture.failedFuture(new IllegalStateException("release"));s.retained=false;s.source=null;s.epoch++;return CompletableFuture.completedFuture(null);}
 CompletableFuture<Void> release(Slot s,boolean reuse){if(reuse)reused=s;return release(s);}
 METHODS
 static void check(boolean v,String why){if(!v)throw new AssertionError(why);}
 static Bundle request(){Bundle b=new Bundle();for(String k:new String[]{"cacheScope","preloadScope","source","audio"})b.put(k,k);b.put("preloadToken","prepared");b.put("position",50L);return b;}
 Slot old(){Slot s=new Slot();s.source.put("source","previous");slots[0]=s;preloadOwners.put("prepared",0);return s;}
 static Bundle hit(boolean value){Bundle b=new Bundle();b.put("preloadAvailable",value);return b;}
 static final String A="BV1LpMJ6BE4s:39787823780",B="BV1bDPNztEmD:36446866863",C="BV1phryBNE4E:35432039936",D="BV1VPBYBVEhy:34986329628",E="BV1QU6oB7EKj:123";
 static Bundle window(boolean enabled,String... candidates){Bundle b=new Bundle();b.put("enabled",enabled);b.put("candidates",new ArrayList<>(Arrays.asList(candidates)));return b;}
 Check full(){slotCount=4;String[] names={A,B,C,E};for(int i=0;i<4;i++){Slot s=new Slot();s.index=i;s.touched=i==1?1:10+i;s.source.put("preloadToken","held_"+i);slots[i]=s;preloadCandidates.put("held_"+i,names[i]);}playbackCandidates=Arrays.asList(A,B,C,D);return this;}
 static void checkFreshFirstCardWithParkedWorkers(){
  Check refresh=new Check();
  refresh.slotCount=4;
  refresh.preloadControl=window(true,A,B,C,D);
  refresh.preloadControl.putInt("priorityCount",4);
  refresh.rememberPlaybackWindow(refresh.preloadControl);
  for(int i=0;i<3;i++){
   Slot parked=refresh.slot(i);
   parked.source=request();
   parked.source.putString("source","previous_"+i);
   parked.retained=true;
  }
  Slot empty=refresh.slot(3);
  Bundle first=request();
  first.putLong("position",0L);
  first.putString("preloadCandidate",A);
  check(refresh.preloadOwnerIndex(first,true)==empty.index,"Fresh first card ignored an idle worker");
  check(refresh.select(first).join()==empty && refresh.releases==0,"First click must preserve the preload and all three checkpoints");
 }
 static void checkRankedAssignments(){
  Check ranks=new Check();
  ranks.preloadControl=window(true,A,B,C,D);
  ranks.rememberPlaybackWindow(ranks.preloadControl);
  Bundle third=request();third.put("position",0L);third.putString("preloadCandidate",C);
  check(ranks.preloadOwnerIndex(third,true)==2,"An out-of-order visible preload took the first card's worker");
  ranks.rememberPlaybackWindow(window(true,C,B,A,D));
  check(ranks.preloadOwnerIndex(third,true)==2,"A list reorder migrated an existing token");
  Bundle resume=request();resume.putString("preloadToken","resume");resume.putString("preloadCandidate",C);
  check(ranks.preloadOwnerIndex(resume,true)==1,"A resume displaced a visible head assignment");
  ranks.slot(0).source=new Bundle();
  Bundle busy=new Bundle(third);busy.putString("preloadToken","other");
  check(ranks.preloadOwnerIndex(busy,true)==2 && ranks.releases==0,"A visible preload targeted an occupied rank slot");
 }
 static void checkVisibleCardWithOwnerFromAnotherPage(boolean spare) {
  Check c=new Check();c.slotCount=4;c.scope="preloadScope";
  c.preloadControl=window(true,A,B,C,D);c.preloadControl.putInt("priorityCount",4);
  c.rememberPlaybackWindow(c.preloadControl);
  for(int i=0;i<4;i++)c.slot(i);
  c.slots[0].source=request();
  if(!spare)c.slots[1].source=request();
  // B kept worker 3 when it moved from the detail recommendations into the second home position.
  Bundle second=request();second.putLong("position",0);second.putString("preloadToken","second");second.putString("preloadCandidate",B);
  c.preloadOwners.put("second",3);c.listPreloads.put(B,second);
  Bundle third=new Bundle(second);third.putString("preloadToken","third");third.putString("preloadCandidate",C);
  check(c.preloadOwnerIndex(third,true)==2,"Third card lost its available ranked worker");c.listPreloads.put(C,third);
  Bundle fourth=new Bundle(second);fourth.putString("preloadToken","fourth");fourth.putString("preloadCandidate",D);
  int owner=c.preloadOwnerIndex(fourth,true);
  check(owner==(spare?1:3),"Fourth card shared the second card's worker despite an available idle worker, or displaced a parked player");
  check(c.preloadOwnerIndex(second,true)==3 && c.preloadOwnerIndex(fourth,true)==owner && c.releases==0,"Assigning a new card moved an existing item");
 }
 static void checkCheckpointBesideFreshCard() {
  for(int available:List.of(2,3,-1)) {
   Check c=new Check();c.slotCount=4;c.preloadControl=window(true,A,B,C,D);
   c.preloadControl.putInt("priorityCount",4);c.rememberPlaybackWindow(c.preloadControl);
   Bundle previous=request();previous.putLong("position",0L);previous.putString("preloadToken","previous");previous.putString("preloadCandidate",B);
   check(c.preloadOwnerIndex(previous,true)==1,"Previous card was not on its ranked worker");
   c.listPreloads.put(B,previous);c.nextPreloadOwner=1;
   for(int n:new int[]{2,3,0}){if(n==available) break;Slot parked=c.slot(n);parked.source=request();parked.retained=true;}
   Bundle next=request();next.putLong("position",6000L);next.putString("preloadToken","resume");next.putString("preloadCandidate",C);
   int owner=c.preloadOwnerIndex(next,true);
   check(owner==(available<0?1:available),"Checkpoint shared the preceding card despite a free worker, or displaced a parked session");
   check(c.preloadOwnerIndex(next,true)==owner && c.releases==0,"Checkpoint moved after assignment");
  }
 }
 static void checkVisibleNeighborAfterFirstFour() {
  Check c=new Check();c.slotCount=4;
  c.preloadControl=window(true,A,B,C,D,E);
  c.preloadControl.putInt("priorityCount",5);c.rememberPlaybackWindow(c.preloadControl);
  Slot parked=c.slot(0);parked.retained=true;parked.source=request();parked.source.putString("preloadCandidate",A);
  Bundle fourth=request();fourth.putString("preloadToken","fourth");fourth.putString("preloadCandidate",D);fourth.put("position",0L);
  int owner=c.preloadOwnerIndex(fourth,true);check(owner==3,"Fourth card not on its ranked worker");c.listPreloads.put(D,fourth);
  c.nextPreloadOwner=owner;
  Bundle fifth=request();fifth.putString("preloadToken","fifth");fifth.putString("preloadCandidate",E);fifth.put("position",0L);
  int next=c.preloadOwnerIndex(fifth,true);
  check(next!=owner,"Opening card four would interrupt card five on the same worker");
  c.nextPreloadOwner=owner;
  check(c.preloadOwnerIndex(fifth,true)==next && parked.retained && c.releases==0,"Neighbor placement changed an owner or a checkpoint");
  Bundle other=new Bundle(fifth);other.putString("preloadToken","not-adjacent");c.nextPreloadOwner=2;
  check(c.preloadOwnerIndex(other,true)==2,"A noncolliding visible preload was moved");
  other.putString("preloadToken","checkpoint");other.put("position",9000L);c.nextPreloadOwner=owner;
  check(c.preloadOwnerIndex(other,true)==owner,"Positive checkpoint was remapped as a fresh card");
  other.putString("preloadToken","offscreen");other.put("position",0L);c.nextPreloadOwner=owner;c.visibleCount=4;
  check(c.preloadOwnerIndex(other,true)==owner,"Offscreen item changed workers");
 }
 static void checkCheckpointAfterReturningHome(int spare, boolean sameSource) {
  Check c=new Check();c.slotCount=4;
  c.preloadControl=window(true,A,B,C,D);c.preloadControl.putInt("priorityCount",4);
  c.rememberPlaybackWindow(c.preloadControl);
  Slot parent=c.slot(0);parent.source=request();
  parent.source.putString("source",sameSource?"source":"previous");
  parent.checkpoint.putLong("position",6000);
  for(int i=1;i<4;i++){
   Slot s=c.slot(i);
   if(i>1 && i!=spare){s.source=request();s.source.putString("source","parked"+i);}
  }
  Bundle previous=request();previous.putString("preloadToken","previous");
  previous.putString("preloadCandidate",B);previous.putLong("position",0);
  check(c.preloadOwnerIndex(previous,true)==1,"Unexpected preceding card owner");
  c.listPreloads.put(B,previous);c.nextPreloadOwner=0;
  Bundle resume=request();resume.putString("preloadCandidate",C);resume.putLong("position",6000);
  resume.putBoolean("preferPreloadOwner",true);
  int owner=c.preloadOwnerIndex(resume,true);
  check(owner==(sameSource||spare<0?0:spare),"Resume would have to leave its prepared worker or interrupt the preceding card");
  if(sameSource || spare>=0)check(c.select(resume).join()==c.slots[owner],"Resume opened on a different worker");
  c.nextPreloadOwner=1;
  check(c.preloadOwnerIndex(resume,true)==owner && parent.retained && c.releases==0,"Resume moved or displaced a retained session");
 }
 static void checkDetailBesideNextListVideo(int startingSlot, boolean freeWorker, long checkpoint, String scope, int expected) {
  Check c=new Check();c.slotCount=4;c.scope="account";
  c.slot(0).source=request();c.active=c.slot(1);c.active.source=request();c.slot(2);
  if(freeWorker)c.slot(3);else c.slot(3).source=request();
  c.preloadControl=window(true,D,B,C);c.preloadControl.putInt("priorityCount",2);
  c.rememberPlaybackWindow(c.preloadControl);c.nextListCandidate=C;
  Bundle next=request();next.putString("preloadToken","checkpoint");next.putString("preloadScope",scope);
  next.putLong("position",checkpoint);next.putString("preloadKey","exact");c.listPreloads.put(C,next);
  c.preloadOwners.put("checkpoint",2);c.nextPreloadOwner=startingSlot;
  Bundle detail=request();detail.putString("preloadToken","child");detail.putString("preloadCandidate",D);detail.putLong("position",0);
  int first=c.preloadOwnerIndex(detail,true);
  check(first==expected,"First detail recommendation displaced the next list video or a parked player");
  check(c.preloadOwnerIndex(detail,true)==first && c.preloadOwners.get("checkpoint")==2 && c.releases==0,"Existing items must retain their worker");
 }
 static void checkReorderedNeighbor(boolean spareWorker) {
  String last="BV1241czkEPs:123";
  Check c=new Check();c.slotCount=4;
  c.preloadControl=window(true,last);c.preloadControl.putInt("priorityCount",1);
  c.rememberPlaybackWindow(c.preloadControl);
  Bundle sixth=request();sixth.putString("preloadToken","sixth");sixth.putString("preloadCandidate",last);sixth.putLong("position",0);
  check(c.preloadOwnerIndex(sixth,true)==0,"Previous first card started on the wrong worker");c.listPreloads.put(last,sixth);
  c.preloadControl=window(true,A,B,C,D,E,last);c.preloadControl.putInt("priorityCount",6);
  c.rememberPlaybackWindow(c.preloadControl);
  for(int i=0;i<4;i++)c.slot(i);
  c.slot(0).source=request();c.slot(2).source=request();
  if(!spareWorker)c.slot(1).source=request();
  Bundle fourth=request();fourth.putString("preloadToken","fourth");fourth.putString("preloadCandidate",D);fourth.putLong("position",0);
  check(c.preloadOwnerIndex(fourth,true)==3,"Fourth card lost its worker");c.listPreloads.put(D,fourth);
  c.nextPreloadOwner=0;
  Bundle fifth=request();fifth.putString("preloadToken","fifth");fifth.putString("preloadCandidate",E);fifth.putLong("position",0);
  int owner=c.preloadOwnerIndex(fifth,true);
  check(owner==(spareWorker?1:0),"Fifth card collided with the existing sixth card or displaced a parked session");
  check(c.preloadOwnerIndex(sixth,true)==0 && c.preloadOwnerIndex(fifth,true)==owner && c.releases==0,"Existing ownership changed after reorder");
 }
 static void checkRelatedOwner(long position, boolean idle, String candidate, int expected) {
  Check c=new Check();c.slotCount=4;
  c.active=c.slot(0);c.active.source=request();c.active.source.putString("preloadCandidate",A);
  c.slot(1).retired=true;c.slot(2).source=request();if(idle)c.slot(3);else c.slot(3).source=request();
  c.preloadControl=window(true,B,C);c.preloadControl.putInt("priorityCount",2);c.rememberPlaybackWindow(c.preloadControl);
  Bundle entry=request();entry.putString("preloadToken","child");entry.putString("preloadCandidate",candidate);entry.put("position",position);
  check(c.preloadOwnerIndex(entry,true)==expected,"Wrong worker for top related video at "+position);
  c.nextPreloadOwner=1;
  check(c.preloadOwnerIndex(entry,true)==expected && c.releases==0,"Existing preload changed worker or interrupted playback");
 }
 public static void main(String[] args){
  checkDetailBesideNextListVideo(2,true,6000,"account",3);
  checkDetailBesideNextListVideo(1,true,6000,"account",3);
  checkDetailBesideNextListVideo(2,false,6000,"account",2);
  checkDetailBesideNextListVideo(1,false,6000,"account",2);
  checkDetailBesideNextListVideo(2,true,0,"account",3);
  checkDetailBesideNextListVideo(1,true,0,"account",3);
  checkDetailBesideNextListVideo(2,false,0,"account",2);
  checkDetailBesideNextListVideo(2,true,-1,"account",2);
  checkDetailBesideNextListVideo(2,true,0,"another account",2);
  checkDetailBesideNextListVideo(2,true,6000,"another account",2);
  checkRelatedOwner(7000,true,B,3);checkRelatedOwner(0,true,B,3);
  checkRelatedOwner(370000,false,B,0);checkRelatedOwner(7000,true,C,0);
  Check waiting=new Check();waiting.slotCount=4;
  waiting.active=waiting.slot(0);waiting.active.source=request();waiting.active.source.putString("preloadToken","playing");waiting.active.source.putString("preloadCandidate",A);
  waiting.slot(1).source=request();waiting.slot(2).retired=true;waiting.slot(3);
  waiting.preloadControl=window(true,A,B,C,E,"BV0000000001:1","BV0000000002:2",D);
  waiting.preloadControl.putInt("priorityCount",6);waiting.rememberPlaybackWindow(waiting.preloadControl);
  Bundle neighbor=request();neighbor.putString("preloadCandidate",D);neighbor.put("position",0L);
  check(waiting.preloadOwnerIndex(neighbor,true)==3,"Late seventh candidate queued on active parent despite an idle worker");
  waiting.slots[3].source=request();waiting.nextPreloadOwner=0;
  check(waiting.preloadOwnerIndex(neighbor,true)==3,"Previously assigned media changed owner");
  neighbor.putString("preloadToken","no-idle");
  check(waiting.preloadOwnerIndex(neighbor,true)==0,"All workers busy must preserve existing round robin");
  check(waiting.releases==0,"Preload assignment evicted a retained player");
  checkVisibleNeighborAfterFirstFour();
  checkReorderedNeighbor(true);checkReorderedNeighbor(false);
  checkRankedAssignments();checkCheckpointBesideFreshCard();
  checkCheckpointAfterReturningHome(2,false);checkCheckpointAfterReturningHome(3,false);
  checkCheckpointAfterReturningHome(-1,false);checkCheckpointAfterReturningHome(2,true);
  checkFreshFirstCardWithParkedWorkers();
  checkVisibleCardWithOwnerFromAnotherPage(true);
  checkVisibleCardWithOwnerFromAnotherPage(false);
  Check flow=new Check().full();flow.scope="account";flow.visibleCount=2;
  Bundle root=request();root.put("position",0L);root.putBoolean("preferPreloadOwner",true);
  flow.preloadCandidates.put("prepared",A);
  Bundle adjacent=request();adjacent.put("position",6000L);adjacent.putString("preloadKey","media-at-6000");adjacent.put("preloadToken","next");adjacent.put("preloadScope","account");flow.listPreloads.put(B,adjacent);
  check(B.equals(flow.nextVisibleCandidate(root)),"Visible neighbor was not identified");
  root.put("position",5000L);check(flow.nextVisibleCandidate(root)==null,"Resume reserved a sibling");root.put("position",0L);
  root.putBoolean("preferPreloadOwner",false);check(flow.nextVisibleCandidate(root)==null,"Nested page reserved a sibling");root.putBoolean("preferPreloadOwner",true);
  flow.visibleCount=1;check(flow.nextVisibleCandidate(root)==null,"Offscreen neighbor reserved");flow.visibleCount=2;
  flow.scope="other";flow.nextListCandidate=B;flow.preloadOwners.put("next",0);
  flow.preloadGate(flow.slots[0]).join();check(!flow.slots[0].gate.containsKey("nextListKey"),"Different account reserved a sibling");

  Check visible=new Check().full();Slot outside=visible.slots[3],wanted=visible.slots[1];check(visible.freeSlot().join()==outside && wanted.retained,"Visible B was evicted instead of off-page E");

  Check pinned=new Check().full();Slot pinnedB=pinned.slots[1];Bundle bRequest=request();bRequest.put("preloadToken","held_1");pinned.rememberSource(pinnedB,bRequest);pinned.preloadCandidates.clear();check(pinned.playbackPriority(pinnedB)==1,"Owner table expiry erased a retained source identity");
  Bundle renewed=request();renewed.put("preloadToken","new_token");pinned.rememberSource(pinnedB,renewed);check(pinned.playbackPriority(pinnedB)==1,"Same-source token refresh erased retained identity");
  Bundle different=request();different.put("source","different");pinned.rememberSource(pinnedB,different);check(pinned.playbackPriority(pinnedB)==Integer.MAX_VALUE,"Different media inherited old identity");
  Bundle lateIdentity=request();lateIdentity.put("preloadToken","prepared");lateIdentity.put("preloadCandidate",B);pinned.preloadOwnerIndex(lateIdentity,true);check(pinned.playbackPriority(pinnedB)==1,"A late preload failed to identify the existing source");
  Check paused=new Check().full();paused.rememberPlaybackWindow(window(false));check(paused.freeSlot().join().index==3,"Pausing preload IO erased page priorities before open");
  Check changedPage=new Check().full();changedPage.rememberPlaybackWindow(window(true,E,A,B,C));check(changedPage.freeSlot().join().index==2,"New page ranking was ignored");
  Check emptyPage=new Check().full();emptyPage.rememberPlaybackWindow(window(true));check(emptyPage.freeSlot().join().index==1,"Empty new page did not restore LRU fallback");
  Check unknown=new Check().full();unknown.preloadCandidates.clear();check(unknown.freeSlot().join().index==1,"Unknown identities lost deterministic LRU fallback");
  Check protectedActive=new Check().full();protectedActive.active=protectedActive.slots[3];check(protectedActive.freeSlot().join().index==2 && protectedActive.active.retained,"Current playback was selected for eviction");
  Check valuable=new Check().full();Slot valuableOwner=valuable.slots[0];valuable.preloadOwners.put("prepared",0);valuableOwner.probe.complete(hit(true));check(valuable.select(request()).join().index==3 && valuableOwner.retained,"Prepared media discarded a higher-priority retained session");
  Check sibling=new Check().full();
  Slot preparedOwner=sibling.slots[0], offPage=sibling.slots[3];
  sibling.preloadOwners.put("prepared",0);
  preparedOwner.probe.complete(hit(true));
  Bundle siblingEntry=request();siblingEntry.put("position",0L);siblingEntry.putBoolean("preferPreloadOwner",true);
  check(sibling.select(siblingEntry).join()==preparedOwner && offPage.retained && sibling.releases==1,
          "A root list entry moved prepared media between two occupied workers");
  for (boolean ranked : new boolean[]{true, false}) {
   Check resume=new Check().full();
   if (!ranked) resume.rememberPlaybackWindow(window(true));
   Slot recent=resume.slots[0], expected=resume.evictionSlot(false);
   resume.preloadOwners.put("prepared",0);recent.probe.complete(hit(true));
   Bundle revisit=request();revisit.putBoolean("preferPreloadOwner",true);
   check(recent!=expected && resume.select(revisit).join()==expected && recent.retained,
         "Resuming another list video discarded a higher-ranked or more recently played session");
  }
  Check sameScreen=new Check().full();
  sameScreen.rememberPlaybackWindow(window(true,A,B,C,E));sameScreen.visibleCount=4;
  sameScreen.preloadOwners.put("prepared",0);sameScreen.slots[0].probe.complete(hit(true));
  Bundle resumeVisible=request();resumeVisible.putBoolean("preferPreloadOwner",true);
  check(sameScreen.select(resumeVisible).join()==sameScreen.slots[1] && sameScreen.slots[3].retained,
        "Revisiting evicted the just-watched fourth visible video while an older visible session remained");
  Check spare=new Check();Slot only=spare.old();only.probe.complete(hit(true));
  check(spare.select(resumeVisible).join()!=only && only.retained && spare.releases==0,
        "Revisiting evicted a parked player despite an empty worker");
  Check oldOwner=new Check().full();
  oldOwner.preloadOwners.put("prepared",3);oldOwner.slots[3].probe.complete(hit(true));
  Bundle resumeOld=request();resumeOld.putBoolean("preferPreloadOwner",true);
  check(oldOwner.select(resumeOld).join()==oldOwner.slots[3] && oldOwner.reused==oldOwner.slots[3],
        "Resuming discarded the prepared player even though its worker was the eviction target");
  Check early=new Check().full();
  early.scope="scope";
  Bundle hint=new Bundle();hint.putString("candidate",D);hint.putString("preloadScope","scope");
  Bundle source=request();source.put("position",0L);source.putString("preloadCandidate",D);source.putString("preloadScope","scope");
  early.listPreloads.put(D,source);early.preloadOwners.put("prepared",0);
  Slot busy=early.slots[0];busy.source.putString("preloadCandidate",A);
  early.slots[1].source.putString("preloadCandidate",D);
  early.prepareListEntry(hint).join();
  check(early.probes==0,"A retained return target was reset");
  early.slots[1].source.putString("preloadCandidate",B);
  early.slots[3]=null;
  early.prepareListEntry(hint).join();
  check(early.probes==0,"A free worker existed");
  early.slots[3]=early.new Slot();
  source.put("position",6000L);
  check(early.prepareListEntry(hint).isDone() && early.probes==0,"A checkpoint preload triggered a fresh list entry reset");
  source.put("position",0L);
  CompletableFuture<Void> preparing=early.prepareListEntry(hint);
  check(early.probes==1 && busy.availability.getBoolean("requireAccepted") && early.releases==0,
        "List entry must verify native acceptance before resetting a parked player");
  busy.probe.complete(hit(true));preparing.join();
  check(early.releases==1 && !busy.retained,"Verified worker was not prepared early");
  for (String change : Arrays.asList("account","replacement","epoch")) {
   Check stale=new Check().full();
   stale.scope="scope";
   stale.listPreloads.put(D,source);
   stale.preloadOwners.put("prepared",0);
   Slot original=stale.slots[0];
   CompletableFuture<Void> pendingHint=stale.prepareListEntry(hint);
   check(stale.probes==1 && !pendingHint.isDone(),"Missing pending readiness check");
   switch(change) {
    case "account": stale.scope="other"; break;
    case "replacement": stale.slot(0); break;
    case "epoch": original.epoch++; break;
   }
   original.probe.complete(hit(true));
   pendingHint.join();
   check(stale.releases==0 && original.retained,"Late entry hint discarded playback after "+change);
  }
  Check lateRank=new Check().full();Slot rankOwner=lateRank.slots[0];lateRank.preloadOwners.put("prepared",0);CompletableFuture<Slot> rankResult=lateRank.select(request());lateRank.rememberPlaybackWindow(window(true,E,C,B,A));rankOwner.probe.complete(hit(true));check(rankResult.join()==rankOwner,"Late native availability ignored latest page ranking");
  Check malformed=new Check().full();for(String bad:new String[]{"", "BVbad:1", "BV1LpMJ6BE4s:0"}){try{malformed.rememberPlaybackWindow(window(true,bad));throw new AssertionError("Invalid candidate accepted");}catch(IllegalArgumentException expected){}}check(malformed.playbackCandidates.equals(Arrays.asList(A,B,C,D)),"Invalid update mutated page ranking");
  Bundle tooMany=window(true);for(int i=0;i<65;i++)tooMany.getStringArrayList("candidates").add(A);try{malformed.rememberPlaybackWindow(tooMany);throw new AssertionError("Unbounded window accepted");}catch(IllegalArgumentException expected){}
  Check firstScope=new Check().full();firstScope.syncScope(request()).join();check(firstScope.playbackCandidates.size()==4,"Initial scope erased current page ranking");
  Check account=new Check().full();account.scope="old";account.preloadOwners.put("prepared",0);account.syncScope(request()).join();check(account.playbackCandidates.isEmpty()&&account.preloadCandidates.isEmpty()&&account.preloadOwners.isEmpty(),"Account change retained old identities or ranking");
  Check c=new Check();Slot owner=c.old();owner.probe.complete(hit(true));check(c.select(request()).join()==owner,"Prepared media was routed away from its owning process");check(c.releases==1&&c.allocations==0,"Direct handoff must release only the old player");
  Check miss=new Check();Slot m=miss.old();m.probe.complete(hit(false));check(miss.select(request()).join()!=m&&miss.releases==0,"Cache miss evicted retained playback");
  for (int ownerIndex : new int[]{3, 1}) for (boolean fromList : new boolean[]{true, false}) for (long position : new long[]{0, 50}) {
   Check rapid=new Check().full(); Slot pendingOwner=rapid.slots[ownerIndex];
   rapid.preloadOwners.put("prepared",ownerIndex);pendingOwner.stable=new CompletableFuture<>();pendingOwner.checkpoint=null;
   Bundle click=request();click.putBoolean("preferPreloadOwner",fromList);click.put("position",position);
   check(rapid.select(click).join()==rapid.slots[3] && rapid.releases==1,"Rapid entry changed the eviction order");
   check((rapid.reused!=null)==(fromList && position==0 && ownerIndex==3),"Committed fresh entry rebuilt the evicted preload owner's player or reused the wrong player");
  }
  Check pending=new Check();Slot p=pending.old();p.stable=new CompletableFuture<>();p.probe.complete(hit(true));check(pending.select(request()).join()!=p&&pending.releases==0&&pending.probes==0,"Unsettled checkpoint discarded or waited on");
  Check failed=new Check();Slot f=failed.old();f.probe.completeExceptionally(new IllegalStateException("probe"));check(failed.select(request()).join()!=f&&failed.releases==0,"Probe failure evicted retained playback");
  Check late=new Check();Slot l=late.old();CompletableFuture<Slot> result=late.select(request());l.retired=true;l.probe.complete(hit(true));check(result.join()!=l&&late.releases==0,"Late probe reused retired worker");
  Check changed=new Check();Slot x=changed.old();CompletableFuture<Slot> changedResult=changed.select(request());x.epoch++;x.probe.complete(hit(true));check(changedResult.join()!=x&&changed.releases==0,"Probe result crossed slot generation");
  Check stop=new Check();Slot s=stop.old();stop.releaseFails=true;s.probe.complete(hit(true));try{stop.select(request()).join();throw new AssertionError("Release failure was hidden");}catch(CompletionException expected){}check(stop.allocations==0,"Failed release opened another worker");
  Check same=new Check();Slot held=same.old();held.source=request();held.checkpoint.put("position",50L);check(same.select(request()).join()==held&&same.probes==0&&same.releases==0,"Same-video restore lost priority");
  Check duplicate=new Check();Slot resident=duplicate.old();resident.source=request();
  resident.checkpoint.put("position",50L);Bundle resumeRequest=request();
  check(duplicate.holdsPreloadPosition(resumeRequest),"Settled matching resume was queued again");
  resumeRequest.put("position",51L);check(!duplicate.holdsPreloadPosition(resumeRequest),"A different resume point was skipped");
  resumeRequest.put("position",0L);resident.checkpoint.put("position",0L);check(!duplicate.holdsPreloadPosition(resumeRequest),"Initial media was skipped");
  resumeRequest=request();resident.checkpoint.put("position",50L);
  for(String key:new String[]{"cacheScope","preloadScope","source","audio","preloadToken"}){
   Bundle differentRequest=new Bundle(resumeRequest);differentRequest.putString(key,"different");
   check(!duplicate.holdsPreloadPosition(differentRequest),"Reused a different "+key);
  }
  resident.retired=true;check(!duplicate.holdsPreloadPosition(resumeRequest),"Retired worker still counted");
  resident.retired=false;resident.checkpoint=null;check(!duplicate.holdsPreloadPosition(resumeRequest),"Unsettled worker still counted");
  Check noToken=new Check();Slot nt=noToken.old();Bundle no=request();no.remove("preloadToken");check(noToken.select(no).join()!=nt&&noToken.probes==0,"Unidentified source probed native media");
  Check cold=new Check();check(cold.select(request()).join().index==0&&cold.probes==0,"Empty owner gained extra lookup");
  for(int count:new int[]{3,4}) {
  Check routes=new Check();routes.slotCount=count;
  for(int i=0;i<30;i++){Bundle q=request();q.put("preloadToken","video_"+i);int bucket=routes.preloadOwnerIndex(q,true);check(bucket==i%count,"First candidates did not use separate workers");check(routes.preloadOwnerIndex(q,false)==bucket,"Candidate changed owner");}
  for(int i=0;i<200;i++){Bundle q=request();q.put("preloadToken","later_"+i);q.put("preloadCandidate",String.format("BV%010d:%d",i,i+1));routes.preloadOwnerIndex(q,true);}
  check(routes.preloadOwners.size()==128&&routes.preloadCandidates.size()==128&&routes.preloadOwners.keySet().containsAll(routes.preloadCandidates.keySet()),"Identity table grew beyond owner bound");
  check(routes.preloadOwnerIndex(request(),false)==-1,"An unknown token gained an owner");
  Bundle invalid=request();invalid.put("preloadToken","../invalid");try{routes.preloadOwnerIndex(invalid,true);throw new AssertionError("Invalid token accepted");}catch(IllegalArgumentException expected){}
  for(int budget:new int[]{1,4}) for(int turn=0;turn<count;turn++){
   routes.gateParallelism=budget;routes.preloadTurn=turn;int sum=0;
   for(int i=0;i<count;i++){Slot v=routes.new Slot();v.index=i;routes.preloadGate(v).join();if(v.gate.getBoolean("allowed"))sum+=(Integer)v.gate.get("parallelism");}
   check(sum==budget,"Per-worker concurrency multiplied the global budget");
  }
  Slot reserved=routes.new Slot();reserved.index=1;
  Slot unrelated=routes.new Slot();unrelated.index=0;
  routes.scope="account";routes.nextListCandidate=B;routes.listPreloads.put(B,adjacent);routes.preloadOwners.put("next",1);
  routes.preloadTurn=1;routes.nextPreloadTurn=8100;routes.gateParallelism=1;
  routes.preloadGate(reserved).join();routes.preloadGate(unrelated).join();
  check(reserved.gate.getBoolean("allowed")&&reserved.gate.getLong("preloadTurnEnd")==8100,"Reserved worker missed its turn deadline");
  check("media-at-6000".equals(reserved.gate.getString("nextListKey")) && !unrelated.gate.containsKey("nextListKey"),"The protected worker did not receive the exact prepared checkpoint");
  Bundle advanced=new Bundle(adjacent);advanced.putString("preloadKey","media-at-12000");routes.listPreloads.put(B,advanced);
  routes.preloadGate(reserved).join();check("media-at-12000".equals(reserved.gate.getString("nextListKey")),"Updated checkpoint kept the stale reservation");
  check(!unrelated.gate.containsKey("preloadTurnEnd"),"Unrelated worker inherited the reservation deadline");
  routes.gateParallelism=4;routes.preloadGate(reserved).join();
  check(!reserved.gate.containsKey("preloadTurnEnd"),"Unrestricted IO inherited an expired read turn");
  routes.opening=true;Slot blocked=routes.new Slot();routes.preloadGate(blocked).join();check(!blocked.gate.getBoolean("allowed"),"Opening did not suspend preload IO");
  }
  Check distributed=new Check();Slot a=distributed.old();Slot b=distributed.new Slot();b.index=1;b.source=null;distributed.slots[1]=b;distributed.preloadOwners.put("next",1);Bundle next=request();next.put("preloadToken","next");check(distributed.select(next).join()==b&&distributed.releases==0&&a.retained,"New preload destroyed another worker's checkpoint");
  Slot cslot=distributed.new Slot();cslot.index=2;cslot.source=null;distributed.slots[2]=cslot;distributed.preloadOwners.put("third",2);Bundle third=request();third.put("preloadToken","third");check(distributed.select(third).join()==cslot&&distributed.releases==0,"Third preload crossed processes");
  a.source=request();a.checkpoint.put("position",50L);check(distributed.select(request()).join()==a&&distributed.releases==0,"Returning A lost retained priority after other owners");
  System.out.println("Visible-page eviction, paused ranking, scope reset, bounded identities, direct handoff and async boundaries passed");
 }
}
'''.replace('METHODS',methods)
with tempfile.TemporaryDirectory(prefix='coordinator-preload-') as temp:
 p=Path(temp);(p/'Check.java').write_text(fixture);subprocess.run(['javac','--release','17','-d',temp,str(p/'Check.java')],check=True);subprocess.run(['java','-ea','-cp',temp,'Check'],check=True)
