package com.resvvt.nightanime;
import android.content.Context;
import android.content.res.Configuration;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.regex.*;
import org.json.JSONObject;

// Язык берётся из настроек телефона: русский или английский (все остальные языки видят английский).
// Русская фраза в коде — ключ; перевод лежит в i18n/en.json, общем с iPhone. Вставки в ключе записаны как {}.
final class Lang {
 static volatile boolean english;
 private static volatile Map<String,String> words=Collections.emptyMap();
 private static final Pattern EPISODE=Pattern.compile("(.*?)(\\d[\\d.,\\-–]*) серия(.*)"),SEASON=Pattern.compile("(\\S+) (\\d{4})");
 static void load(Context c,Configuration conf){
  boolean en=true;android.os.LocaleList l=conf.getLocales();
  for(int i=0;i<l.size();i++){String s=l.get(i).getLanguage();if(s.equals("ru")){en=false;break;}if(s.equals("en"))break;}
  if(en&&words.isEmpty())try(InputStream in=c.getAssets().open("en.json")){
   java.io.ByteArrayOutputStream b=new java.io.ByteArrayOutputStream();byte[] buf=new byte[16384];for(int n;(n=in.read(buf))>0;)b.write(buf,0,n);
   JSONObject o=new JSONObject(new String(b.toByteArray(),StandardCharsets.UTF_8));Map<String,String> m=new HashMap<>();for(Iterator<String> k=o.keys();k.hasNext();){String x=k.next();m.put(x,o.getString(x));}words=m;
  }catch(Exception e){en=false;}
  english=en;
 }
 static Locale locale(){return english?Locale.UK:Locale.forLanguageTag("ru");}
 static String t(String key,Object... args){
  String out=key;
  // Пробелы по краям остаются, как были в русской фразе.
  if(english){String core=key.trim(),w=words.get(core);if(w!=null)out=core.length()==key.length()?w:key.replace(core,w);}
  if(args.length==0)return out;
  StringBuilder b=new StringBuilder();int from=0;
  for(Object a:args){int at=out.indexOf("{}",from);if(at<0)break;b.append(out,from,at).append(a);from=at+2;}
  return b.append(out,from,out.length()).toString();
 }
 // Слова с сервера: «ТВ сериал», «Осень 2026», «5 серия», жанры. В памяти и на сервере они хранятся как пришли.
 static String server(String s){
  if(!english||s.isEmpty())return s;
  String w=words.get(s);if(w!=null)return w;
  Matcher m=EPISODE.matcher(s);if(m.matches())return m.group(1)+"Episode "+m.group(2)+m.group(3);
  if(s.startsWith("Глава "))return "Chapter "+s.substring(6);
  m=SEASON.matcher(s);if(m.matches()&&(w=words.get(m.group(1)))!=null)return w+" "+m.group(2);
  return s;
 }
 static String episode(JSONObject ep){return ep==null?"":server(ep.optString("episodeFull"));}
}
