package local.castroom.tv;

import android.app.Activity;
import android.content.*;
import android.media.tv.TvContract;
import android.net.Uri;
import android.util.Log;

final class History {
    private final SharedPreferences prefs;
    private final Context context;
    History(Activity activity){
        context=activity.getApplicationContext();
        prefs=context.getSharedPreferences("progress",Context.MODE_PRIVATE);
    }
    int position(String id){return prefs.getInt("time:"+id,0);}
    void save(String id,int pos,int total){
        if(total<=0||id.length()==0)return;
        if(total-pos<5000)pos=0;
        if(pos==0||pos>5000)prefs.edit().putInt("time:"+id,pos).apply();
    }
    boolean enabled(){return prefs.getBoolean("watchNext",false);}
    void enable(boolean on){prefs.edit().putBoolean("watchNext",on).apply();}
    // The launcher's Watch Next entry intentionally omits personal filenames and artwork.
    synchronized void publish(int pos,int duration){
        try{
            ContentResolver resolver=context.getContentResolver();
            String row=prefs.getString("card",null);
            if(!enabled()||pos<=0||duration<=0){
                if(row!=null)resolver.delete(Uri.parse(row),null,null);
                prefs.edit().remove("card").apply();return;
            }
            ContentValues values=new ContentValues();
            values.put("type",TvContract.WatchNextPrograms.TYPE_MOVIE);
            values.put("watch_next_type",TvContract.WatchNextPrograms.WATCH_NEXT_TYPE_CONTINUE);
            values.put("title","Castroom");
            values.put("episode_title","Continue on this TV");
            values.put("internal_provider_id","castroom-session");
            values.put("duration_millis",duration);
            values.put("last_playback_position_millis",pos);
            values.put("last_engagement_time_utc_millis",System.currentTimeMillis());
            values.put("poster_art_uri","android.resource://"+context.getPackageName()+"/drawable/banner");
            Intent intent=new Intent(context,Player.class).setAction(Intent.ACTION_VIEW).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_SINGLE_TOP);
            values.put("intent_uri",intent.toUri(Intent.URI_INTENT_SCHEME));
            if(row==null||resolver.update(Uri.parse(row),values,null,null)==0){
                Uri result=resolver.insert(TvContract.WatchNextPrograms.CONTENT_URI,values);
                if(result!=null)prefs.edit().putString("card",result.toString()).apply();
            }
        }catch(RuntimeException unavailable){Log.w("Castroom","Watch Next unavailable: "+unavailable.getClass().getSimpleName());}
    }
}
