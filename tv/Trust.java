package local.castroom.tv;

import android.content.SharedPreferences;
import android.util.Base64;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.UUID;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

final class Trust {
    private static String line(Reader in)throws IOException{
        StringBuilder text=new StringBuilder();
        while(text.length()<216){
            int c=in.read();
            if(c==10)return text.toString();
            if(c<32||c>126)break;
            text.append((char)c);
        }
        return "";
    }
    static String[] authenticate(BufferedReader in,OutputStream out,String pin,SharedPreferences prefs)throws IOException{
        String first=line(in);
        String[] request=first.split(" ");
        boolean known=request.length==2&&request[0].equals("HELLO");
        if(known){
            String secret=prefs.getString("sender",null);
            if(secret==null || !request[1].matches("[0-9A-Fa-f-]{36}"))return null;
            String nonce=UUID.randomUUID().toString(),challenge=request[1]+" "+nonce;
            try{
                Mac mac=Mac.getInstance("HmacSHA256");
                mac.init(new SecretKeySpec(Base64.decode(secret,Base64.NO_WRAP),"HmacSHA256"));
                String proof=Base64.encodeToString(mac.doFinal(("TV "+challenge).getBytes(StandardCharsets.UTF_8)),Base64.NO_WRAP);
                out.write((nonce+" "+proof+"\n").getBytes(StandardCharsets.UTF_8));
                String answer=line(in);
                request=answer.split(" ");
                if(request.length!=6||!request[0].equals("KNOWN"))return null;
                byte[] code=mac.doFinal(("MAC "+challenge+" "+answer.substring(0,answer.lastIndexOf(' '))).getBytes(StandardCharsets.UTF_8));
                if(!MessageDigest.isEqual(code,Base64.decode(request[5],Base64.NO_WRAP)))return null;
            }catch(Exception invalid){return null;}
        }
        boolean save=request.length==6&&request[0].equals("SAVE");
        boolean once=request.length==5&&(request[0].equals("CAST1")||request[0].equals("CAST2"));
        if(!known&&(!(save||once)||!request[1].equals(pin)))return null;
        if(!request[2].matches("[0-9]{1,5}")||Integer.parseInt(request[2])<1024||Integer.parseInt(request[2])>65535||
           !request[3].matches("[A-Fa-f0-9-]{36}")||!request[4].matches("0|3|6|10|20"))return null;
        if(save){
            if(!request[5].matches("[A-Za-z0-9+/]{96}"))return null;
            prefs.edit().putString("sender",request[5]).apply();
        }
        return request;
    }
}
