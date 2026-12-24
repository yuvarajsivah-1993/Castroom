package local.castroom.tv;

import java.io.*;
import java.util.*;
import java.util.regex.*;

final class Captions {
    final ArrayList<Integer> start=new ArrayList<>(),end=new ArrayList<>();
    final ArrayList<String> text=new ArrayList<>();
    static int ms(String stamp){
        String[] n=stamp.split("[:,.]");
        return ((Integer.parseInt(n[0])*60+Integer.parseInt(n[1]))*60+Integer.parseInt(n[2]))*1000+Integer.parseInt(n[3]);
    }
    Captions(InputStream stream)throws IOException {
        BufferedReader in=new BufferedReader(new InputStreamReader(stream,"UTF-8"));
        String pattern="(\\d{1,2}:\\d{2}:\\d{2}[,.]\\d{3})";
        Pattern line=Pattern.compile(pattern+"\\s*-->\\s*"+pattern);
        String s;
        int chars=0;
        while((s=in.readLine())!=null&&chars<2000000){
            chars+=s.length();
            Matcher m=line.matcher(s);
            if(!m.find())continue;
            StringBuilder body=new StringBuilder();
            while((s=in.readLine())!=null&&!s.trim().isEmpty()){
                chars+=s.length();if(chars>2000000)throw new IOException();
                if(body.length()>0)body.append('\n');
                body.append(s.replaceAll("<[^>]*>",""));
            }
            start.add(ms(m.group(1)));end.add(ms(m.group(2)));text.add(body.toString());
        }
    }
    String at(int pos){
        int n=Collections.binarySearch(start,pos);
        if(n<0)n=-n-2;
        return n>=0&&pos<end.get(n)?text.get(n):"";
    }
}
