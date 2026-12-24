package local.castroom.tv;

import android.media.*;
import android.os.*;
import android.view.*;
import java.io.*;
import java.nio.*;
import java.util.concurrent.atomic.*;

final class LiveScreen implements SurfaceHolder.Callback {
    private final Player host;
    private final String url;
    private final int generation;
    private volatile boolean active;
    LiveScreen(Player host,String url,int generation){
        this.host=host;this.url=url;this.generation=generation;
    }
    boolean current(){return active && host.generation==generation;}
    public void surfaceCreated(SurfaceHolder holder){
        active=true;
        host.worker.execute(()->{
            while(current()){
                try(DataInputStream input=new DataInputStream(new BufferedInputStream(host.fetch(url+"screen"),65536))){
                    host.screen=input;
                    play(input,holder.getSurface());
                }catch(IOException|RuntimeException e){
                    if(current()){
                        android.util.Log.w("Castroom","Mirror retry "+e.getClass().getSimpleName());
                        SystemClock.sleep(500);
                    }
                }finally{host.screen=null;}
            }
        });
    }
    public void surfaceDestroyed(SurfaceHolder holder){active=false;}
    public void surfaceChanged(SurfaceHolder holder,int format,int width,int height){}
    private void play(DataInputStream in,Surface surface)throws IOException {
        int w=in.readInt(),h=in.readInt();
        if(w<=0||w>1920||h<=0||h>1080)throw new IOException();
        host.ui.post(()->{
            if(current()){
                View view=host.root.getChildAt(0);
                float scale=Math.min(host.root.getWidth()/(float)w,host.root.getHeight()/(float)h);
                if(view instanceof SurfaceView && scale>0)
                    view.setLayoutParams(new android.widget.FrameLayout.LayoutParams(Math.round(w*scale),Math.round(h*scale),Gravity.CENTER));
            }
        });
        MediaCodec codec=MediaCodec.createDecoderByType("video/avc");
        AudioTrack track=null;
        AtomicBoolean running=new AtomicBoolean(true);
        AtomicInteger rendered=new AtomicInteger();
        Thread drain=null;
        try{
            MediaFormat format=MediaFormat.createVideoFormat("video/avc",w,h);
            format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE,2000000);
            format.setInteger(MediaFormat.KEY_FRAME_RATE,30);
            if(Build.VERSION.SDK_INT>=30 && codec.getCodecInfo().getCapabilitiesForType("video/avc")
                    .isFeatureSupported(MediaCodecInfo.CodecCapabilities.FEATURE_LowLatency))
                format.setInteger(MediaFormat.KEY_LOW_LATENCY,1);
            codec.configure(format,surface,null,0);
            codec.setOnFrameRenderedListener((c,pts,ns)->rendered.incrementAndGet(),host.ui);
            codec.start();
            drain=new Thread(()->{
                MediaCodec.BufferInfo info=new MediaCodec.BufferInfo();
                long displayAt=0;
                try{
                    while(current()&&running.get()){
                        int out=codec.dequeueOutputBuffer(info,10000);
                        if(out>=0){
                            // Absorb short Wi-Fi bursts without queuing a long delay.
                            long now=System.nanoTime();
                            displayAt+=33_333_333L;
                            if(displayAt<now || displayAt>now+130_000_000L)
                                displayAt=now+65_000_000L;
                            codec.releaseOutputBuffer(out,displayAt);
                        }
                    }
                }catch(IllegalStateException e){running.set(false);}
            },"Castroom-display");
            drain.start();
            byte[] block=new byte[2000000];
            long pts=0;
            int submitted=0;
            int signals=0;
            while(current()&&running.get()){
                int size=in.readInt();
                if(size==0)continue;
                if(size>block.length||size< -65536)throw new IOException();
                in.readFully(block,0,Math.abs(size));
                if(size<0){
                    if(size%4!=0)throw new IOException();
                    if(track==null){
                        int min=AudioTrack.getMinBufferSize(48000,AudioFormat.CHANNEL_OUT_STEREO,AudioFormat.ENCODING_PCM_16BIT);
                        track=new AudioTrack.Builder().setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).build())
                            .setAudioFormat(new AudioFormat.Builder().setSampleRate(48000).setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build()).setBufferSizeInBytes(Math.max(min,30720)).build();
                        track.play();
                    }
                    int written=track.write(block,0,-size,AudioTrack.WRITE_NON_BLOCKING);
                    if(written<0)throw new IOException();
                    for(int j=1;j<written;j+=2){
                        if(Math.abs((int)block[j])>1){signals++;break;}
                    }
                }else{
                    int index=codec.dequeueInputBuffer(250000);
                    if(index<0)throw new IOException();
                    ByteBuffer buffer=codec.getInputBuffer(index);
                    if(buffer==null||buffer.capacity()<size)throw new IOException();
                    buffer.clear();buffer.put(block,0,size);
                    pts=Math.max(pts+1,System.nanoTime()/1000);
                    codec.queueInputBuffer(index,0,size,pts,0);submitted++;
                }
                if(current())host.report="SCREEN "+rendered.get()+" "+w+"x"+h+" "+(track==null?0:track.getPlaybackHeadPosition())+" "+signals+" "+submitted;
            }
        }finally{
            running.set(false);
            if(drain!=null)try{drain.join(500);}catch(InterruptedException e){Thread.currentThread().interrupt();}
            if(track!=null)track.release();
            codec.release();
        }
    }
}
