"""Run the real pause-query handler with independent input and render queues."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'android/app/src/main/java/com/example/piliplus/official/OfficialRuntime.java').read_text()
signature = 'private boolean rendererPaused('
pos = source.index(signature)
handler = source[pos:source.index('\n    }', pos) + 6]
fixture = '''
import java.lang.reflect.Field;
import java.util.ArrayDeque;
class Check {
    static class Surface { boolean valid=true; boolean isValid(){return valid;} }
    static class Renderer { private volatile int mVideoSizeSyncState; int drawn; }
    static class Worker extends ArrayDeque<Runnable> {
        boolean post(Runnable task){return add(task);}
        void drain(){while(!isEmpty()) remove().run();}
    }
    final Worker worker=new Worker();
    final Renderer renderer=new Renderer();
    Object externalRenderer=renderer;
    Surface outputSurface=new Surface();
    int outputWindowGeneration=4;
    long generation=7, firstTextureGeneration=7;
    boolean wantedPlaying=true;
    static void preloadTrace(String msg){}
    static Object invoke(Object r,String action){
        if(!action.equals("refreshWindowNow"))throw new AssertionError(action);
        ((Renderer)r).drawn++;
        return null;
    }
    HANDLER
    boolean query(){return rendererPaused(renderer,7,outputSurface,4);}
    static void check(boolean value,String text){if(!value)throw new AssertionError(text);}
    public static void main(String[] args){
        Check c=new Check();
        check(!c.query(),"running intent"); c.worker.drain();
        check(c.renderer.drawn==0,"no texture before first input");
        c.query(); c.query();
        c.renderer.mVideoSizeSyncState=1;
        c.worker.drain(); c.query(); c.worker.drain();
        check(c.renderer.drawn==1,"missed first texture must be drawn once");
        for(int transition=0;transition<7;transition++){
            c=new Check(); c.query(); c.renderer.mVideoSizeSyncState=1;
            switch(transition){
                case 0:c.generation++;break;
                case 1:c.externalRenderer=new Renderer();break;
                case 2:c.outputWindowGeneration++;break;
                case 3:c.outputSurface=new Surface();break;
                case 4:c.outputSurface.valid=false;break;
                case 5:c.wantedPlaying=false; check(c.query(),"pause intent");break;
                case 6:c.firstTextureGeneration=-1;break;
            }
            c.worker.drain();check(c.renderer.drawn==0,"stale redraw "+transition);
        }
        c=new Check();Object differentRuntime=new Object();
        c.externalRenderer=differentRuntime;
        check(!c.rendererPaused(differentRuntime,7,c.outputSurface,4),"unknown renderer intent");
        c.worker.drain(); check(c.firstTextureGeneration==-1,"unsupported renderer disabled");
    }
}
'''.replace('HANDLER', handler)
with tempfile.TemporaryDirectory(prefix='pili-first-texture-') as folder:
    f = Path(folder) / 'Check.java'
    f.write_text(fixture)
    subprocess.run(['javac','-d',folder,f],check=True)
    subprocess.run(['java','-cp',folder,'Check'],check=True)
assert 'return rendererPaused(renderer, token, surface, window);' in source
assert 'firstTextureGeneration = startPosition == 0 && !hdr && !request.getBoolean("preserveOutput")' in source
for entry in ('void surface(Surface surface)', 'void play(boolean value)', 'void seek(long position)'):
    pos = source.index(entry)
    assert 'firstTextureGeneration = -1;' in source[pos:source.index('\n    }',pos)]
print('Initial texture ordering and ownership passed')
