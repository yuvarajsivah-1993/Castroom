package local.castroom.tv;
import android.app.*;
import android.os.*;
import android.graphics.*;
import android.view.*;
import android.widget.*;
import android.net.*;
import android.net.nsd.*;
import android.media.MediaPlayer;
import org.json.*;
import java.net.*;
import java.io.*;
import java.util.*;
import java.util.concurrent.*;
import java.security.SecureRandom;
import static android.view.KeyEvent.*;

public class Player extends Activity {
    History history;
    String identity;
    boolean inBackground,resumePlaying;
    int stoppedAt;
    long checkpoint;
    TextView subtitle;
    Captions external;
    boolean useExternal;
    int activeText=-1;
    ExecutorService frames=Executors.newSingleThreadExecutor();
    boolean fetching;
    Bitmap thumb;
    int thumbTime=-1;
    void previewFrame(){
        if(fetching||!scrubbing||isPhoto)return;
        int t=preview/1000;
        if(thumbTime==t)return;
        int g=generation;
        String url=base+"frame/"+index+"/"+t;
        fetching=true;
        frames.execute(()->{
            Bitmap image=null;
            try(InputStream in=fetch(url)){image=BitmapFactory.decodeStream(in);}catch(Exception ignored){}
            Bitmap result=image;
            ui.post(()->{
                fetching=false;
                if(g==generation&&scrubbing){thumb=result;thumbTime=t;overlay.invalidate();}
            });
        });
    }
    void checkpoint(boolean advertise){
        if(!ready||isPhoto||movie==null||identity==null)return;
        int duration=movie.getDuration(),position=movie.getCurrentPosition();
        if(duration<=0)return;
        history.save(identity,position,duration);
        if(advertise&&history.enabled())worker.execute(()->history.publish(position,duration));
    }
    void restart(){
        history.save(identity,0,1);seek(0);
    }
    void settings(){
        if(!ready||player==null||isPhoto)return;
        final int g=generation;
        final MediaPlayer current=player;
        ArrayList<String> labels=new ArrayList<>();
        ArrayList<Runnable> actions=new ArrayList<>();
        labels.add("Start from beginning");actions.add(this::restart);
        for(int rate:new int[]{50,75,100,125,150,200}){
            labels.add("Speed    "+speedLabel(rate)+"×"+(rate==percent?"     ✓":""));
            actions.add(()->setSpeed(rate));
        }
        labels.add(history.enabled()?"Remove from Watch Next":"Show on Watch Next");
        actions.add(()->{
            history.enable(!history.enabled());
            if(history.enabled())checkpoint(true);else worker.execute(()->history.publish(0,0));
            Toast.makeText(this,history.enabled()?"Watch Next enabled":"Watch Next off",Toast.LENGTH_SHORT).show();
        });
        labels.add("Subtitles off");actions.add(()->captions(-1));
        if(queue.optJSONObject(index).optBoolean("subtitles")){
            labels.add("Subtitles    SRT");actions.add(()->captions(-2));
        }
        MediaPlayer.TrackInfo[] tracks=current.getTrackInfo();
        for(int i=0;i<tracks.length;i++){
            int type=tracks[i].getTrackType();
            if(type!=2&&type!=3&&type!=4)continue;
            final int n=i;
            String language=tracks[i].getLanguage();
            labels.add((type==2?"Audio":"Subtitles")+"    "+(i+1)+"  ·  "+language);
            actions.add(()->{if(type==2)current.selectTrack(n);else captions(n);});
        }
        new AlertDialog.Builder(this).setTitle("Playback options").setItems(labels.toArray(new String[0]),(dialog,i)->{
            if(g==generation&&ready)try{actions.get(i).run();}catch(RuntimeException e){Toast.makeText(this,"Track unavailable",Toast.LENGTH_SHORT).show();}
        }).show();
    }
    final Runnable syncCaptions=new Runnable(){
        public void run(){
            if(!useExternal||external==null||!ready||movie==null)return;
            String line=external.at(movie.getCurrentPosition());
            if(!line.contentEquals(subtitle.getText()))subtitle.setText(line);
            ui.postDelayed(this,120);
        }
    };
    void captions(int n){
        ui.removeCallbacks(syncCaptions);
        useExternal=n==-2;subtitle.setText("");
        if(activeText>=0)try{player.deselectTrack(activeText);}catch(RuntimeException ignored){}
        activeText=-1;
        if(n>=0){player.selectTrack(n);activeText=n;}
        if(!useExternal)return;
        if(external!=null){syncCaptions.run();return;}
        int g=generation;
        String path=base+"caption/"+index;
        worker.execute(()->{
            try(InputStream in=fetch(path)){
                Captions lines=new Captions(in);
                ui.post(()->{if(g==generation&&useExternal){external=lines;syncCaptions.run();}});
            }catch(IOException e){ui.post(()->{if(g==generation)Toast.makeText(this,"Captions unavailable",Toast.LENGTH_SHORT).show();});}
        });
    }
    static String speedLabel(int value){return value%100==0?String.valueOf(value/100):String.valueOf(value/100f);}
    FrameLayout root;
    Transport overlay;
    VideoView movie;
    ImageView image;
    Handler ui=new Handler(Looper.getMainLooper());
    ExecutorService worker=Executors.newSingleThreadExecutor();
    volatile ServerSocket server;
    volatile Socket link;
    volatile int generation;
    String base;
    volatile String report="LOADING";
    boolean repeat,muted;
    int volume=100;
    MediaPlayer player;
    final Runnable tick=new Runnable(){
        public void run(){
            if(!inBackground&&queue!=null&&overlay!=null){
                int pos=0,dur=0;
                if(ready&&!isPhoto){pos=movie.getCurrentPosition();dur=movie.getDuration();
                    long now=SystemClock.elapsedRealtime();
                    if(now-checkpoint>=5000){checkpoint=now;checkpoint(false);}
                    if(paused||pos!=lastPosition||scrubbing){lastMotion=now;}
                    else if(now-lastMotion>12000){lastMotion=now;reconnect();ui.postDelayed(this,500);return;}
                    lastPosition=pos;}
                report="STATE "+index+" "+(failed?"ERROR":!ready?"LOADING":buffering&&!paused?"BUFFERING":paused?"PAUSED":"PLAYING")+" "+pos+" "+dur+" "+(muted?0:volume)+" "+(repeat?1:0)+" "+movieBuffer()+" "+seconds+" "+speedLabel(percent);
                if(ready&&overlay.getVisibility()==View.VISIBLE&&!scrubbing)overlay.invalidate();
            }
            if(base!=null)ui.postDelayed(this,500);
        }
    };
    int movieBuffer(){return movie==null?0:movie.getBufferPercentage();}
    void command(String cmd){
        if(inBackground&&!cmd.equals("STOP"))return;
        if(cmd.equals("STOP")){pair("Sharing ended");return;}
        if(queue==null)return;
        if(cmd.equals("REFRESH")){refreshList();return;}
        if(cmd.startsWith("ITEM ")){int i=Integer.parseInt(cmd.substring(5));if(i>=0&&i<queue.length())playSelected(i);return;}
        if(cmd.equals("BROWSE")){if(browser==null)openLibrary();else if(overlay!=null)closeLibrary();return;}
        if(overlay==null)return;
        if(cmd.equals("NEXT"))next(false);
        else if(cmd.equals("PREV"))browse(index-1);
        else if(cmd.equals("TOGGLE"))toggle(KEYCODE_MEDIA_PLAY_PAUSE);
        else if(cmd.equals("REPEAT")){repeat=!repeat;info("");}
        else if(cmd.matches("RATE (50|75|100|125|150|200)"))setSpeed(Integer.parseInt(cmd.substring(5)));
        else if(cmd.equals("SPEED"))setSpeed(percent==100?200:100);
        else if(cmd.equals("MUTE")){if(volume==0){volume=100;muted=false;}else muted=!muted;applyVolume();}
        else if(cmd.startsWith("VOLUME ")){volume=Math.max(0,Math.min(100,Integer.parseInt(cmd.substring(7))));muted=false;applyVolume();}
        else if(cmd.startsWith("SEEK "))seek(Integer.parseInt(cmd.substring(5)));
        else if(cmd.startsWith("STEP ")&&ready&&!isPhoto)seek(shownPosition()+Integer.parseInt(cmd.substring(5)));
        else if(cmd.startsWith("DELAY ")){
            seconds=Integer.parseInt(cmd.substring(6));
            if(isPhoto){paused=seconds==0;schedule();info("");}
        }
    }
    void applyVolume(){
        float level=muted?0:volume/100f;
        if(player!=null&&ready)player.setVolume(level,level);
    }
    void toggle(int k){
        if(!ready){if(failed)show(index);return;}
        paused=(k==KEYCODE_MEDIA_PLAY_PAUSE)?!paused:k==KEYCODE_MEDIA_PAUSE;
        if(isPhoto){if(seconds==0&&!paused)seconds=6;schedule();}
        else if(paused)movie.pause();else movie.start();
        info("");
    }
    void seek(int at){
        if(isPhoto||!ready)return;
        int t=Math.max(0,Math.min(movie.getDuration()-1,at));
        lastSeek=SystemClock.elapsedRealtime();seekTarget=t;
        if(player!=null)player.seekTo(t,MediaPlayer.SEEK_CLOSEST);else movie.seekTo(t);info("Seek   "+time(t));
    }
    JSONArray queue;
    int index,seconds;
    boolean paused,ready,isPhoto,failed,buffering;
    int resumeAt,retries;
    int lastPosition;
    long lastMotion;
    long lastSeek;
    int seekTarget;

    void reconnect(){
        if(retries<2){
            int attempt=retries+1;
            int position=lastPosition;
            boolean keepPaused=paused;
            show(index);
            retries=attempt;resumeAt=position;paused=keepPaused;
            info("Reconnecting…");
        }else fail();
    }
    final Runnable advance=()->next(true);
    final Runnable hide=()->{overlay.focus=-1;overlay.setVisibility(View.GONE);};
    int dp(int x){return (int)(x*getResources().getDisplayMetrics().density);}
    TextView text(String s,int size,int color){
        TextView v=new TextView(this);v.setText(s);v.setTextColor(color);v.setTextSize(size);v.setGravity(Gravity.CENTER);v.setPadding(0,dp(5),0,dp(5));return v;
    }
    String address(){
        ConnectivityManager cm=getSystemService(ConnectivityManager.class);
        LinkProperties p=cm.getLinkProperties(cm.getActiveNetwork());
        if(p!=null)for(LinkAddress a:p.getLinkAddresses())if(a.getAddress() instanceof Inet4Address)return a.getAddress().getHostAddress();
        return null;
    }
    public void onCreate(Bundle b){
        super.onCreate(b);history=new History(this);
        root=new FrameLayout(this);setContentView(root);
        getWindow().getDecorView().setSystemUiVisibility(5894);
    }
    protected void onStart(){
        super.onStart();inBackground=false;
        if(base==null)pair("");
        else if(overlay!=null){
            int t=stoppedAt;show(index);paused=!resumePlaying;resumeAt=t;
        }
    }
    protected void onPause(){
        resumePlaying=!paused;
        if(ready&&movie!=null){stoppedAt=movie.getCurrentPosition();checkpoint(true);movie.pause();}
        super.onPause();
    }
    protected void onStop(){
        if(base==null||queue==null){reset();}else{
            inBackground=true;ui.removeCallbacks(advance);generation++;
            if(movie!=null){movie.stopPlayback();ready=false;player=null;}
        }
        super.onStop();
    }
    protected void onDestroy(){reset();frames.shutdownNow();worker.shutdownNow();super.onDestroy();}
    NsdManager.RegistrationListener registration;
    void advertise(){
        NsdServiceInfo record=new NsdServiceInfo();
        record.setServiceName("Castroom "+Build.MODEL);
        record.setServiceType("_castroom._tcp.");
        record.setPort(49716);
        registration=new NsdManager.RegistrationListener(){
            public void onServiceRegistered(NsdServiceInfo s){}
            public void onServiceUnregistered(NsdServiceInfo s){}
            public void onRegistrationFailed(NsdServiceInfo s,int e){}
            public void onUnregistrationFailed(NsdServiceInfo s,int e){}
        };
        try{getSystemService(NsdManager.class).registerService(record,NsdManager.PROTOCOL_DNS_SD,registration);}
        catch(RuntimeException unavailable){registration=null;}
    }
    void reset(){
        checkpoint(false);
        InputStream open=screen;if(open!=null)new Thread(()->{try{open.close();}catch(IOException ignored){}}).start();
        if(registration!=null){
            try{getSystemService(NsdManager.class).unregisterService(registration);}
            catch(RuntimeException ignored){}
            registration=null;
        }
        cancelScan();generation++;ui.removeCallbacksAndMessages(null);
        report="LOADING";player=null;overlay=null;
        Socket old=link;link=null;if(old!=null)try{old.shutdownInput();}catch(IOException ignored){}
        ServerSocket s=server;server=null;if(s!=null)try{s.close();}catch(IOException ignored){}
        if(movie!=null){movie.stopPlayback();movie=null;}
        image=null;queue=null;base=null;browser=null;listing=null;nextItems.clear();selected=0;libraryMode=false;root.removeAllViews();root.setKeepScreenOn(false);
    }
    void pair(String message){
        reset();int g=generation;
        String ip=address(),pin=String.valueOf(100000+new SecureRandom().nextInt(900000));
        root.setBackgroundColor(0xff10192b);
        LinearLayout box=new LinearLayout(this);box.setOrientation(LinearLayout.VERTICAL);box.setGravity(Gravity.CENTER);
        root.addView(box,-1,-1);
        ImageView logo=new ImageView(this);
        logo.setImageResource(getApplicationInfo().icon);
        box.addView(logo,dp(72),dp(72));
        box.addView(text("Play from your Mac",36,Color.WHITE));
        box.addView(text("Enter this TV address and code in Castroom",17,0xffbecde1));
        box.addView(text(ip==null?"Check your Wi-Fi":ip,25,Color.WHITE));
        box.addView(text(pin.substring(0,3)+" "+pin.substring(3),55,0xff5de3cf));
        TextView hint=text(message.isEmpty()?"OK   Refresh code      •      Menu   Forget Mac      •      Back   Exit":message,15,0xffbecde1);box.addView(hint);
        if(ip==null)return;
        ui.postDelayed(()->{if(g==generation)pair("Code refreshed");},900000);
        new Thread(()->{
            try(ServerSocket s=new ServerSocket()){
                s.setReuseAddress(true);s.bind(new InetSocketAddress(ip,49716));s.setSoTimeout(1000);
                if(g!=generation)return;
                server=s;
                ui.post(()->{if(generation==g)advertise();});
                int misses=0;
                while(generation==g){
                    try(Socket client=s.accept()){
                        client.setSoTimeout(2500);
                        BufferedReader r=new BufferedReader(new InputStreamReader(client.getInputStream()));
                        String[] args=Trust.authenticate(r,client.getOutputStream(),pin,getPreferences(MODE_PRIVATE));
                        if(generation!=g)return;
                        if(args==null){
                            client.getOutputStream().write('0');
                            if(++misses>=5){ui.post(()->{if(g==generation)pair("Code refreshed");});return;}
                            continue;
                        }
                        String url="http://"+client.getInetAddress().getHostAddress()+":"+args[2]+"/"+args[3]+"/";
                        client.getOutputStream().write('1');
                        s.close();
                        ui.post(()->{if(g==generation){load(url,Integer.parseInt(args[4]));link=client;}else try{client.close();}catch(IOException ignored){}});
                        try{listen(client,r,args[0].equals("CAST1"));}
                        finally{ui.post(()->{if(link==client)restore(client,url);});}
                        return;
                    }catch(SocketTimeoutException ignored){}
                    catch(IOException disconnected){if(s.isClosed())return;}
                }
            }catch(IOException e){ui.post(()->{if(generation==g)hint.setText("Press OK to reconnect");});}
        }).start();
    }
    void listen(Socket client,BufferedReader r,boolean legacy)throws IOException{
        client.setSoTimeout(500);
        client.setTcpNoDelay(true);
        StringBuilder pending=new StringBuilder();
        long last=0;
        while(true){
            long now=SystemClock.elapsedRealtime();
            if(now-last>=450){
                if(legacy)client.getOutputStream().write(2);
                else client.getOutputStream().write((report+"\n").getBytes("UTF-8"));
                last=now;
            }
            try{
                int ch=r.read();if(ch<0)break;
                if(ch==10){
                    final String cmd=pending.toString();pending.setLength(0);
                    if(cmd.matches("REFRESH|BROWSE|STOP|NEXT|PREV|TOGGLE|REPEAT|MUTE|SPEED|(VOLUME|ITEM|SEEK|STEP|DELAY|RATE) -?[0-9]{1,9}"))
                        ui.post(()->{if(link==client)command(cmd);});
                }else if(pending.length()<48)pending.append((char)ch);
                else break;
            }catch(SocketTimeoutException timeout){}
        }
        if(link!=client)client.getOutputStream().write("END\n".getBytes("UTF-8"));
    }
    void restore(Socket lost,String url){
        if(link!=lost)return;
        new Thread(()->{
            long until=SystemClock.elapsedRealtime()+15500;
            while(link==lost&&SystemClock.elapsedRealtime()<until){
                try(Socket retry=new Socket()){
                    URL endpoint=new URL(url+"reconnect");
                    retry.connect(new InetSocketAddress(endpoint.getHost(),endpoint.getPort()),1600);
                    retry.setSoTimeout(2000);
                    retry.getOutputStream().write(("GET "+endpoint.getPath()+" HTTP/1.1\r\nHost: "+endpoint.getAuthority()+"\r\nConnection: Upgrade\r\nUpgrade: castroom\r\n\r\n").getBytes("UTF-8"));
                    BufferedReader reader=new BufferedReader(new InputStreamReader(retry.getInputStream()));
                    if(!"HTTP/1.1 101 Switching Protocols".equals(reader.readLine()))throw new IOException();
                    for(int i=0;i<8;i++){String header=reader.readLine();if(header==null)throw new IOException();if(header.isEmpty())break;}
                    if(link!=lost)return;
                    ui.post(()->{
                        if(link==lost){
                            link=retry;
                            if(failed&&movie!=null)reconnect();
                        }else try{retry.close();}catch(IOException ignored){}
                    });
                    try{listen(retry,reader,false);}finally{ui.post(()->{if(link==retry)restore(retry,url);});}
                    return;
                }catch(IOException e){SystemClock.sleep(650);}
            }
            ui.post(()->{if(link==lost)pair("Sharing ended");});
        }).start();
    }
    InputStream fetch(String url)throws IOException {
        HttpURLConnection c=(HttpURLConnection)new URL(url).openConnection();
        c.setInstanceFollowRedirects(false);c.setConnectTimeout(6000);c.setReadTimeout(12000);
        if(c.getResponseCode()!=200){c.disconnect();throw new IOException();}
        return c.getInputStream();
    }
    final ArrayDeque<Integer> nextItems=new ArrayDeque<>();
    boolean libraryMode;
    LinearLayout browser;
    ListView listing;
    TextView caption;
    int selected;
    void refreshList(){
        final Socket session=link;
        final String endpoint=base+"list";
        worker.execute(()->{
            try(InputStream in=fetch(endpoint);BufferedReader br=new BufferedReader(new InputStreamReader(in,"UTF-8"))){
                JSONArray updated=new JSONArray(br.readLine());
                if(updated.length()>5000)return;
                for(int i=0;i<updated.length();i++){updated.getJSONObject(i).getString("name");updated.getJSONObject(i).getBoolean("photo");}
                ui.post(()->{
                    if(session==null||link!=session||queue==null||updated.length()<=queue.length())return;
                    int old=queue.length();
                    queue=updated;
                    if(libraryMode)for(int i=old;i<queue.length();i++)nextItems.addLast(i);
                    if(browser!=null)redrawLibrary();
                    Toast.makeText(this,"Added "+(queue.length()-old)+" to the queue",Toast.LENGTH_SHORT).show();
                });
            }catch(Exception e){ui.post(()->{if(session==link)Toast.makeText(this,"Could not update queue",Toast.LENGTH_SHORT).show();});}
        });
    }
    void redrawLibrary(){
        if(browser==null)return;
        int pos=listing.getSelectedItemPosition();
        caption.setText(queue.length()+" items    •    "+nextItems.size()+" queued       OK  Play       →  Add next       ←  Remove");
        ((BaseAdapter)listing.getAdapter()).notifyDataSetChanged();
        if(pos>=0)listing.setSelection(pos);
    }
    void openLibrary(){
        if(browser!=null||queue==null)return;
        if(overlay!=null){overlay.focus=-1;ui.removeCallbacks(advance);}
        browser=new LinearLayout(this);browser.setOrientation(LinearLayout.VERTICAL);
        browser.setBackgroundColor(0xf70b1321);browser.setPadding(dp(46),dp(22),dp(46),dp(22));
        String folder=queue.optJSONObject(0).optString("folder","");
        TextView title=text(folder.isEmpty()?"Now playing  /  Queue":folder.split("/")[0],27,Color.WHITE);
        title.setGravity(Gravity.START);browser.addView(title);
        caption=text("",15,0xff86e7da);caption.setGravity(Gravity.START);browser.addView(caption);
        listing=new ListView(this);
        listing.setDivider(null);listing.setSelector(android.R.color.transparent);
        listing.setDividerHeight(dp(4));listing.setVerticalScrollBarEnabled(false);
        listing.setAdapter(new BaseAdapter(){
            public int getCount(){return queue==null?0:queue.length();}
            public Object getItem(int id){return queue.optJSONObject(id);}
            public long getItemId(int id){return id;}
            public View getView(int id,View recycled,ViewGroup parent){
                TextView row=(TextView)recycled;
                if(row==null){
                    row=text("",17,Color.WHITE);row.setGravity(Gravity.START|Gravity.CENTER_VERTICAL);
                    row.setSingleLine();row.setEllipsize(android.text.TextUtils.TruncateAt.MIDDLE);
                    row.setPadding(dp(18),0,dp(18),0);
                    row.setLayoutParams(new AbsListView.LayoutParams(-1,dp(54)));
                    int[][] states={{android.R.attr.state_selected},{}};
                    row.setTextColor(new android.content.res.ColorStateList(states,new int[]{0xff0c1628,0xffedf3ff}));
                    android.graphics.drawable.StateListDrawable bg=new android.graphics.drawable.StateListDrawable();
                    for(int j=0;j<2;j++){
                        android.graphics.drawable.GradientDrawable shape=new android.graphics.drawable.GradientDrawable();
                        shape.setColor(j==0?0xff7df1d8:0xff182537);shape.setCornerRadius(dp(10));bg.addState(states[j],shape);
                    }
                    row.setBackground(bg);
                }
                JSONObject item=queue.optJSONObject(id);
                String folder=item.optString("folder","");
                int slash=folder.indexOf('/');
                String path=slash<0?"":folder.substring(slash+1)+"  /  ";
                String tag=nextItems.contains(id)?"Queued":overlay!=null&&id==index?"Current":item.optBoolean("photo")?"Photo":"Video";
                row.setText((id+1)+"     "+tag+"       "+path+item.optString("name"));return row;
            }
        });
        browser.addView(listing,new LinearLayout.LayoutParams(-1,0,1));
        root.addView(browser,-1,-1);redrawLibrary();listing.requestFocus();
        listing.setSelection(overlay==null?selected:index);
        if(overlay==null)report="LIBRARY "+queue.length();
    }
    void closeLibrary(){
        if(browser==null)return;
        selected=Math.max(0,listing.getSelectedItemPosition());
        root.removeView(browser);browser=null;listing=null;
        if(isPhoto&&overlay!=null)schedule();
    }
    void playSelected(int i){
        nextItems.remove(Integer.valueOf(i));closeLibrary();show(i);
    }
    void next(boolean natural){
        if(!nextItems.isEmpty()){playSelected(nextItems.removeFirst());return;}
        if(natural&&libraryMode&&!repeat&&!isPhoto){
            selected=(index+1)%queue.length();
            generation++;ui.removeCallbacks(hide);
            if(movie!=null)movie.stopPlayback();
            movie=null;player=null;overlay=null;ready=false;browser=null;root.removeAllViews();openLibrary();return;
        }
        if(natural)show(index+1);else browse(index+1);
    }
    volatile InputStream screen;
    void mirror(String url,int g,boolean avc){
        root.removeAllViews();
        if(avc){
            report="SCREEN 0";
            SurfaceView view=new SurfaceView(this);
            view.getHolder().addCallback(new LiveScreen(this,url,g));
            root.addView(view,-1,-1);
            return;
        }
        ImageView display=new ImageView(this);
        display.setScaleType(ImageView.ScaleType.FIT_CENTER);root.addView(display,-1,-1);
        report="SCREEN 0";
        worker.execute(()->{
            java.util.concurrent.atomic.AtomicBoolean pending=new java.util.concurrent.atomic.AtomicBoolean();
            int received=0;
            while(generation==g&&!inBackground){
                try(DataInputStream in=new DataInputStream(new BufferedInputStream(fetch(url+"screen"),65536))){
                    screen=in;
                    while(generation==g&&!inBackground){
                        int size=in.readInt();
                        if(size==0)continue;
                        if(size<0||size>2000000)throw new IOException();
                        byte[] data=new byte[size];in.readFully(data);
                        if(!pending.compareAndSet(false,true))continue;
                        BitmapFactory.Options bounds=new BitmapFactory.Options();bounds.inJustDecodeBounds=true;
                        BitmapFactory.decodeByteArray(data,0,size,bounds);
                        if(bounds.outWidth>1920||bounds.outHeight>1080)throw new IOException();
                        Bitmap frame=BitmapFactory.decodeByteArray(data,0,size);
                        if(frame!=null)report="SCREEN "+(++received);
                        ui.post(()->{if(g==generation&&frame!=null)display.setImageBitmap(frame);pending.set(false);});
                    }
                }catch(IOException broken){if(generation==g)SystemClock.sleep(600);}
                finally{screen=null;}
            }
        });
    }
    void load(String url,int delay){
        reset();base=url;seconds=delay;int g=generation;
        root.setKeepScreenOn(true);root.setBackgroundColor(Color.BLACK);
        TextView loading=text("Opening media…",20,Color.WHITE);
        root.addView(loading,-1,-1);
        repeat=false;muted=false;volume=100;
        ui.post(tick);
        worker.execute(()->{
            try(InputStream in=fetch(url+"list");BufferedReader br=new BufferedReader(new InputStreamReader(in,"UTF-8"))){
                JSONArray list=new JSONArray(br.readLine());if(list.length()==0||list.length()>5000)throw new IOException();
                for(int i=0;i<list.length();i++){
                    JSONObject item=list.getJSONObject(i);
                    item.getString("name");item.getBoolean("photo");
                }
                ui.post(()->{if(g==generation){if(list.optJSONObject(0).optBoolean("screen")){mirror(url,g,list.optJSONObject(0).optBoolean("avc"));return;}queue=list;libraryMode=list.optJSONObject(0).has("folder");
                    if(libraryMode){root.removeAllViews();openLibrary();}else show(0);}});
            }catch(Exception e){ui.post(()->{if(g==generation)pair("Couldn’t reach the Mac. Check its firewall and try again.");});}
        });
    }
    boolean hasVideo(){
        for(int i=0;i<queue.length();i++)if(!queue.optJSONObject(i).optBoolean("photo"))return true;
        return false;
    }
    void browse(int pos){
        boolean keepPaused=isPhoto&&paused;
        show((pos+queue.length())%queue.length());
        if(keepPaused&&isPhoto)paused=true;
    }
    void show(int pos){
        if(pos>=queue.length()&&!repeat&&(!isPhoto||hasVideo())){pair("Playback complete");return;}
        checkpoint(false);
        ui.removeCallbacks(syncCaptions);
        external=null;activeText=-1;useExternal=false;thumb=null;thumbTime=-1;
        closeLibrary();cancelScan();percent=100;int g=++generation;retries=0;resumeAt=0;lastPosition=0;lastSeek=0;buffering=false;
        ui.removeCallbacks(advance);ui.removeCallbacks(hide);
        if(movie!=null)movie.stopPlayback();
        movie=null;player=null;image=null;root.removeAllViews();
        index=(pos+queue.length())%queue.length();
        identity=queue.optJSONObject(index).optString("identity","");
        resumeAt=history.position(identity);
        String url=base+(queue.optJSONObject(index).optBoolean("adaptive")?"hls/"+index+"/index.m3u8":String.valueOf(index));
        paused=false;ready=false;failed=false;
        isPhoto=queue.optJSONObject(index).optBoolean("photo");
        if(isPhoto){
            paused=seconds==0;image=new ImageView(this);image.setScaleType(ImageView.ScaleType.FIT_CENTER);root.addView(image,-1,-1);
        }else{
            movie=new VideoView(this);
            root.addView(movie,new FrameLayout.LayoutParams(-1,-1,Gravity.CENTER));
        }
        subtitle=text("",20,Color.WHITE);subtitle.setShadowLayer(5,0,2,Color.BLACK);
        FrameLayout.LayoutParams captions=new FrameLayout.LayoutParams(-1,-2,Gravity.BOTTOM);
        captions.bottomMargin=dp(38);root.addView(subtitle,captions);
        overlay=new Transport();
        root.addView(overlay,-1,-1);
        info("Loading…");
        if(isPhoto){
            worker.execute(()->{
                if(g!=generation)return;
                Bitmap bitmap=null;
                for(int attempt=0;attempt<2&&bitmap==null&&g==generation;attempt++){
                    try(InputStream in=fetch(url)){bitmap=BitmapFactory.decodeStream(in);}catch(Exception ignored){}
                }
                final Bitmap b=bitmap;
                ui.post(()->{
                    if(g!=generation)return;
                    if(b==null){fail();return;}
                    image.setImageBitmap(b);ready=true;schedule();info("");
                });
            });
        }else{
            movie.setOnPreparedListener(mp->{if(g==generation&&!failed){player=mp;ready=true;lastMotion=SystemClock.elapsedRealtime();applyVolume();
                mp.setOnTimedTextListener((owner,line)->{if(g==generation&&!useExternal)subtitle.setText(line==null?"":line.getText());});
                if(resumeAt>0&&resumeAt<movie.getDuration()-2000)movie.seekTo(resumeAt);if(!paused)movie.start();info("");}});
            movie.setOnInfoListener((mp,what,extra)->{
                if(g==generation&&ready&&(what==701||what==702)){
                    buffering=what==701;info("");
                }
                return false;
            });
            movie.setOnCompletionListener(mp->{if(g==generation&&ready){
                history.save(identity,0,1);ready=false;advance.run();
            }});
            movie.setOnErrorListener((mp,w,e)->{if(g==generation){if((e==-1004||e==-110||w==100)&&retries<2)reconnect();
                else if(queue.optJSONObject(index).optBoolean("adaptive")){
                    try{queue.optJSONObject(index).put("adaptive",false);}catch(JSONException ignored){}
                    int t=lastPosition;boolean hold=paused;
                    show(index);resumeAt=t;paused=hold;info("Trying original…");
                }else fail();}return true;});
            movie.setVideoURI(Uri.parse(url));
            ui.postDelayed(()->{if(g==generation&&!ready&&!failed){movie.stopPlayback();if(retries<2)reconnect();else fail();}},15000);
        }
    }
    void fail(){cancelScan();overlay.focus=-1;failed=true;ready=false;info("Cannot play this file");}
    void schedule(){ui.removeCallbacks(advance);if(browser==null&&ready&&!paused&&seconds>0&&queue.length()>1)ui.postDelayed(advance,seconds*1000L);}
    String time(int ms){return String.format(Locale.ROOT,"%d:%02d",ms/60000,(ms/1000)%60);}
    // Draw the entire transport in one overlay so the video surface never relayouts.
    class Transport extends View {
        final Paint p=new Paint(Paint.ANTI_ALIAS_FLAG);
        final int mint=0xff64f6ce, pale=0xffc6d0dc;
        final String title;
        final String[] actions={"Previous","Rewind 10 seconds","Pause","Forward 10 seconds","Speed","Mute","Next"};
        String message="";
        int focus=-1;
        Transport(){
            super(Player.this);
            title=queue.optJSONObject(index).optString("name").replaceFirst("(?i)\\.(mov|mp4|mkv|webm|m4v|jpg|jpeg|png|heic)$","");
            setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
        }
        void label(String s,float x,float y,float size,int color,Paint.Align align,boolean bold){
            p.setTextAlign(align);p.setTextSize(size);p.setColor(color);
            p.setTypeface(bold?Typeface.DEFAULT_BOLD:Typeface.DEFAULT);drawCanvas.drawText(s,x,y,p);
        }
        Canvas drawCanvas;
        void triangle(float x,float y,float direction){
            Path path=new Path();
            path.moveTo(x-6*direction,y-10);path.lineTo(x+10*direction,y);path.lineTo(x-6*direction,y+10);
            path.close();drawCanvas.drawPath(path,p);
        }
        void button(int i,float x,float y){
            boolean active=i==focus;
            int ink=active?0xff091223:Color.WHITE;
            p.setColor(active?Color.WHITE:i==2?mint:0xff273344);
            drawCanvas.drawRoundRect(x-33,y-20,x+33,y+20,20,20,p);
            if(i==2)ink=0xff091223;
            p.setColor(ink);
            if(i==0||i==6){
                int dir=i==0?-1:1;triangle(x-dir*2,y,dir);
                drawCanvas.drawRect(x+dir*10-1.5f,y-10,x+dir*10+1.5f,y+10,p);
            }else if(i==2){
                if(paused)triangle(x,y,1);
                else{drawCanvas.drawRoundRect(x-8,y-9,x-3,y+9,1,1,p);drawCanvas.drawRoundRect(x+3,y-9,x+8,y+9,1,1,p);}
            }else if(i==5){
                Path speaker=new Path();speaker.moveTo(x-13,y-4);speaker.lineTo(x-8,y-4);speaker.lineTo(x-1,y-10);
                speaker.lineTo(x-1,y+10);speaker.lineTo(x-8,y+4);speaker.lineTo(x-13,y+4);speaker.close();drawCanvas.drawPath(speaker,p);
                p.setStrokeWidth(2.4f);p.setStyle(Paint.Style.STROKE);
                if(muted||volume==0){drawCanvas.drawLine(x+4,y-5,x+14,y+5,p);drawCanvas.drawLine(x+4,y+5,x+14,y-5,p);}
                else{for(int r:new int[]{8,14})drawCanvas.drawArc(x-r,y-r,x+r,y+r,-40,80,false,p);}
                p.setStyle(Paint.Style.FILL);
            }else label(i==1?"−10":i==3?"+10":speedLabel(percent)+"×",x,y+6,17,ink,Paint.Align.CENTER,true);
        }
        String actionName(){
            if(focus==2)return paused?"Play":"Pause";
            if(focus==4)return percent==100?"Play at 2×":"Normal speed";
            if(focus==5)return muted||volume==0?"Unmute":"Mute";
            return focus>=0?actions[focus]:"";
        }
        Shader shade;
        protected void onDraw(Canvas c){
            super.onDraw(c);
            drawCanvas=c;
            float scale=getWidth()/960f;
            c.save();c.scale(scale,scale);c.translate(0,getHeight()/scale-540);
            if(shade==null)shade=new LinearGradient(0,268,0,540,new int[]{0x0006101d,0xea06101d,0xff060c18},new float[]{0,.57f,1},Shader.TileMode.CLAMP);
            p.setShader(shade);c.drawRect(0,268,960,540,p);p.setShader(null);
            int t=ready&&!isPhoto?shownPosition():0,d=ready&&!isPhoto?Math.max(1,movie.getDuration()):1;
            String state=!ready?message:isPhoto?(paused?"MANUAL":"SLIDESHOW"):scrubbing?"SEEKING":buffering&&!paused?"BUFFERING":paused?"PAUSED":"NOW PLAYING";
            if(scrubbing&&thumb!=null){
                float center=Math.max(140,Math.min(820,48+864f*t/d));
                p.setColor(0xff08131f);c.drawRoundRect(center-88,196,center+88,301,8,8,p);
                p.setFilterBitmap(true);c.drawBitmap(thumb,null,new RectF(center-84,201,center+84,296),p);
            }
            label(state+(repeat?"    •    LOOP":"")+"     "+(index+1)+" / "+queue.length(),48,342,12,mint,Paint.Align.LEFT,true);
            p.setTextSize(22);p.setTypeface(Typeface.DEFAULT_BOLD);
            String line=title;
            if(p.measureText(line)>635)line=line.substring(0,p.breakText(line,true,605,null))+"…";
            label(line,48,372,22,Color.WHITE,Paint.Align.LEFT,true);
            if(!ready||isPhoto){
                label(!ready?(failed?"OK   Retry       ↑ ↓   Skip       Back   Exit":"Connecting to your Mac…"):"←   Previous      OK   Play / pause      →   Next",48,425,16,pale,Paint.Align.LEFT,false);
                c.restore();drawCanvas=null;return;
            }
            label(time(t)+"  /  "+time(d),912,371,16,Color.WHITE,Paint.Align.RIGHT,true);
            float thumb=48+864f*t/d;
            p.setColor(0xff44536a);c.drawRoundRect(48,395,912,400,3,3,p);
            p.setColor(0xff8490a3);c.drawRoundRect(48,395,48+8.64f*movieBuffer(),400,3,3,p);
            p.setColor(mint);c.drawRoundRect(48,395,thumb,400,3,3,p);
            p.setColor(Color.WHITE);c.drawCircle(thumb,397.5f,scrubbing?9:6,p);
            int from=queue.length()>1?0:1,to=queue.length()>1?6:5;
            for(int i=from;i<=to;i++)button(i,480+(i-3)*83,447);
            String tip=focus>=0?actionName()+"      •      ↓   Options":scrubbing?"Release to play from "+time(t):"←  →   Seek     •     Hold to scan     •     ↓  Controls    •    ↑  Library    •    Menu  Options";
            label(tip,480,504,14,pale,Paint.Align.CENTER,false);
            c.restore();drawCanvas=null;
        }
    }
    int percent=100;
    void setSpeed(int rate){
        if(!ready||isPhoto||player==null)return;
        try{
            player.setPlaybackParams(player.getPlaybackParams().setSpeed(rate/100f));
            percent=rate;
            if(paused)player.pause();
        }catch(IllegalStateException|IllegalArgumentException unsupported){percent=100;}
        info("");
    }
    boolean scrubbing;
    int direction,preview;
    long heldAt;
    int clamp(int t){return Math.max(0,Math.min(movie.getDuration()-1,t));}
    int shownPosition(){
        if(scrubbing)return preview;
        if(lastSeek>0&&SystemClock.elapsedRealtime()-lastSeek<750)return seekTarget;
        return movie.getCurrentPosition();
    }
    final Runnable commit=()->{
        if(scrubbing&&ready&&!isPhoto){scrubbing=false;seek(preview);}
    };
    final Runnable scan=new Runnable(){
        public void run(){
            if(!scrubbing||!ready||direction==0)return;
            long held=SystemClock.elapsedRealtime()-heldAt;
            preview=clamp(preview+direction*(held>3000?8000:held>1400?3000:1000));
            previewFrame();overlay.invalidate();ui.postDelayed(this,90);
        }
    };
    void cancelScan(){
        ui.removeCallbacks(scan);ui.removeCallbacks(commit);
        direction=0;scrubbing=false;
    }
    void beginScan(int dir){
        if(!ready||isPhoto||direction!=0)return;
        ui.removeCallbacks(commit);
        preview=clamp(shownPosition()+dir*10000);
        direction=dir;scrubbing=true;heldAt=SystemClock.elapsedRealtime();
        info("");ui.postDelayed(scan,390);
    }
    void endScan(boolean cancelled){
        if(direction==0)return;
        direction=0;ui.removeCallbacks(scan);
        if(cancelled){cancelScan();info("");return;}
        // A second tap updates the preview before a single network seek.
        ui.postDelayed(commit,SystemClock.elapsedRealtime()-heldAt>=390?0:240);
    }
    void info(String msg){
        overlay.message=msg;
        if(overlay.getVisibility()!=View.VISIBLE){
            overlay.setAlpha(0);overlay.setVisibility(View.VISIBLE);
            overlay.animate().alpha(1).setDuration(110).start();
        }
        overlay.setContentDescription(overlay.title+" "+(paused?"Paused":"Playing")+" "+overlay.actionName());
        overlay.invalidate();
        ui.removeCallbacks(hide);
        if(ready&&!scrubbing&&!buffering&&(isPhoto||!paused))ui.postDelayed(hide,overlay.focus>=0?6000:3200);
    }
    void activate(){
        switch(overlay.focus){
            case 0:command("PREV");break;
            case 1:seek(shownPosition()-10000);break;
            case 3:seek(shownPosition()+10000);break;
            case 4:setSpeed(percent==100?200:100);break;
            case 5:command("MUTE");info("");break;
            case 6:command("NEXT");break;
            default:toggle(KEYCODE_MEDIA_PLAY_PAUSE);
        }
    }
    public boolean dispatchKeyEvent(KeyEvent ev){
        int k=ev.getKeyCode();
        if(queue==null)return super.dispatchKeyEvent(ev);
        if(browser!=null){
            if(k==KEYCODE_DPAD_UP||k==KEYCODE_DPAD_DOWN)return super.dispatchKeyEvent(ev);
            if(k==KEYCODE_BACK||k==KEYCODE_DPAD_LEFT||k==KEYCODE_DPAD_RIGHT||k==KEYCODE_DPAD_CENTER||k==KEYCODE_ENTER||k==KEYCODE_MENU){
                if(ev.getAction()==KeyEvent.ACTION_DOWN&&ev.getRepeatCount()==0){
                    int pos=Math.max(0,listing.getSelectedItemPosition());
                    if(k==KEYCODE_BACK||k==KEYCODE_MENU){if(overlay!=null)closeLibrary();else pair("Library closed");}
                    else if(k==KEYCODE_DPAD_RIGHT||k==KEYCODE_DPAD_LEFT){
                        nextItems.remove(Integer.valueOf(pos));
                        if(k==KEYCODE_DPAD_RIGHT)nextItems.addLast(pos);
                        redrawLibrary();
                    }else playSelected(pos);
                }
                return true;
            }
        }
        if(k==KEYCODE_MENU&&ready&&!isPhoto){
            if(ev.getAction()==KeyEvent.ACTION_DOWN&&ev.getRepeatCount()==0)settings();
            return true;
        }
        if(k==KEYCODE_MENU||(k==KEYCODE_DPAD_UP&&overlay!=null&&overlay.focus<0)){
            if(ev.getAction()==KeyEvent.ACTION_DOWN&&ev.getRepeatCount()==0)openLibrary();
            return true;
        }
        if(k==KEYCODE_MEDIA_REWIND)k=KEYCODE_DPAD_LEFT;
        if(k==KEYCODE_MEDIA_FAST_FORWARD)k=KEYCODE_DPAD_RIGHT;
        boolean side=k==KEYCODE_DPAD_LEFT||k==KEYCODE_DPAD_RIGHT;
        boolean ok=k==KEYCODE_DPAD_CENTER||k==KEYCODE_ENTER;
        boolean handled=side||ok||k==KEYCODE_DPAD_UP||k==KEYCODE_DPAD_DOWN||k==KEYCODE_MEDIA_NEXT||k==KEYCODE_MEDIA_PREVIOUS||k==KEYCODE_MEDIA_PLAY||k==KEYCODE_MEDIA_PAUSE||k==KEYCODE_MEDIA_PLAY_PAUSE||k==KEYCODE_MEDIA_STOP||k==KEYCODE_INFO||k==KEYCODE_MENU;
        if(!handled)return super.dispatchKeyEvent(ev);
        if(ev.getAction()==KeyEvent.ACTION_UP){if(side)endScan(ev.isCanceled());return true;}
        if(ev.getAction()!=KeyEvent.ACTION_DOWN)return true;
        int n=ev.getRepeatCount();
        if(side){
            int dir=k==KEYCODE_DPAD_RIGHT?1:-1;
            if(isPhoto){if(n%5==0)browse(index+dir);}
            else if(overlay.focus>=0){
                if(n%4==0){
                    int min=queue.length()>1?0:1;
                    overlay.focus=Math.max(min,Math.min(6-min,overlay.focus+dir));info("");
                }
            }else if(n==0)beginScan(dir);
            return true;
        }
        if(n>0)return true;
        if(scrubbing){ui.removeCallbacks(scan);ui.removeCallbacks(commit);direction=0;commit.run();}
        if(k==KEYCODE_DPAD_DOWN&&overlay!=null&&overlay.focus>=0&&ready&&!isPhoto)settings();
        else if(k==KEYCODE_MEDIA_STOP)pair("Playback stopped");
        else if(k==KEYCODE_MEDIA_NEXT)next(false);
        else if(k==KEYCODE_MEDIA_PREVIOUS)browse(index-1);
        else if(k==KEYCODE_MEDIA_PLAY||k==KEYCODE_MEDIA_PAUSE||k==KEYCODE_MEDIA_PLAY_PAUSE)toggle(k);
        else if(ok)activate();
        else if(isPhoto||!ready){
            if(k==KEYCODE_DPAD_UP||k==KEYCODE_DPAD_DOWN)browse(index+(k==KEYCODE_DPAD_UP?-1:1));
            else info(overlay.message);
        }else{
            overlay.focus=k==KEYCODE_DPAD_UP?-1:2;
            info("");
        }
        return true;
    }
    public boolean onKeyDown(int k,KeyEvent ev){
        if(base==null&&k==KEYCODE_MENU){
            getPreferences(MODE_PRIVATE).edit().remove("sender").apply();pair("Remembered Mac removed");return true;
        }
        if(base==null&&(k==KEYCODE_DPAD_CENTER||k==KEYCODE_ENTER)){
            if(ev.getRepeatCount()==0)pair("");return true;
        }
        return super.onKeyDown(k,ev);
    }
    public void onBackPressed(){
        if(scrubbing){cancelScan();info("");}
        else if(overlay!=null&&overlay.focus>=0){overlay.focus=-1;info("");}
        else if(base!=null)pair("");else finish();
    }
}
