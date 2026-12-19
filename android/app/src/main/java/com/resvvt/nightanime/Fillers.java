package com.resvvt.nightanime;

import android.content.*;
import org.json.*;
import java.io.*;
import java.net.*;
import java.util.*;

// Филлеры, рекапы и оценки серий. Ни Anime 365, ни Шикимори их не знают, а на MyAnimeList всё это есть
// в списке серий (myanimelist.net/anime/<id>/_/episode, по 100 серий на страницу). Jikan, который отдаёт
// то же самое в JSON, из России не открывается, поэтому читаем саму страницу. Ответ хранится:
// у онгоинга (или пока статус неизвестен) сутки, у вышедшего — две недели.
final class Fillers{
 // score — оценки серий из опроса MyAnimeList, от 1 до 5.
 static final class Marks{final Set<Integer> filler=new HashSet<>(),recap=new HashSet<>();final Map<Integer,Double> score=new HashMap<>();long time;boolean ongoing;
  boolean fresh(){return System.currentTimeMillis()-time<(ongoing?86400000L:14*86400000L);}
  boolean same(Marks o){return o!=null&&filler.equals(o.filler)&&recap.equals(o.recap)&&score.equals(o.score);}
 }
 // Без слова «Android»: по нему MAL отдаёт мобильную страницу, где пометок нет.
 static final String AGENT="Yoru/2.3";
 private static final Map<Integer,Marks> cache=new HashMap<>();
 private static final Set<Integer> loading=new HashSet<>();
 private Fillers(){}
 static SharedPreferences prefs(Context c){return c.getSharedPreferences("fillers",Context.MODE_PRIVATE);}

 // Пометки из памяти или с диска; null, если их ещё не загружали.
 static synchronized Marks get(Context c,int mal){
  if(mal<=0)return null;Marks m=cache.get(mal);if(m!=null)return m;
  String s=prefs(c).getString("m-"+mal,null);if(s==null)return null;
  try{JSONObject o=new JSONObject(s);m=new Marks();m.time=o.optLong("t");m.ongoing=o.optBoolean("o",true);
   JSONArray f=o.optJSONArray("f"),r=o.optJSONArray("r");
   if(f!=null)for(int i=0;i<f.length();i++)m.filler.add(f.optInt(i));
   if(r!=null)for(int i=0;i<r.length();i++)m.recap.add(r.optInt(i));
   JSONObject sc=o.optJSONObject("s");
   // В 2.3.10 оценок серий не было: такие записи загружаем заново.
   if(sc==null)m.time=0;else for(Iterator<String> it=sc.keys();it.hasNext();){String k=it.next();try{m.score.put(Integer.parseInt(k),sc.optDouble(k));}catch(NumberFormatException ignored){}}
   cache.put(mal,m);return m;}catch(JSONException e){return null;}
 }

 // Загружает пометки, если их нет или они устарели (в фоновом потоке). Возвращает свежие или прежние.
 static Marks load(Context c,int mal,boolean ongoing){
  Marks old=get(c,mal);if(mal<=0||(old!=null&&old.fresh()))return old;
  synchronized(Fillers.class){if(!loading.add(mal))return old;}
  try{
   Marks m=new Marks();m.ongoing=ongoing;
   for(int offset=0;offset<3000;offset+=100){
    HttpURLConnection x=(HttpURLConnection)new URL("https://myanimelist.net/anime/"+mal+"/_/episode"+(offset>0?"?offset="+offset:"")).openConnection();
    String html;
    try{x.setConnectTimeout(15000);x.setReadTimeout(20000);x.setRequestProperty("User-Agent",AGENT);
     int code=x.getResponseCode();
     if(code==404&&offset>0)break;
     if(code!=200)return old;
     html=Shikimori.read(x.getInputStream());
    }finally{x.disconnect();}
    int rows=parse(html,m);
    if(rows<100)break;
    Thread.sleep(600);
   }
   m.time=System.currentTimeMillis();
   JSONObject o=new JSONObject().put("t",m.time).put("o",m.ongoing).put("f",new JSONArray(m.filler)).put("r",new JSONArray(m.recap));
   JSONObject sc=new JSONObject();for(Map.Entry<Integer,Double> e:m.score.entrySet())sc.put(""+e.getKey(),e.getValue());o.put("s",sc);
   synchronized(Fillers.class){cache.put(mal,m);}
   prefs(c).edit().putString("m-"+mal,o.toString()).apply();
   return m;
  }catch(Exception e){return old;}
  finally{synchronized(Fillers.class){loading.remove(mal);}}
 }

 // Номера серий с пометками на одной странице; возвращает, сколько серий на ней было.
 static int parse(String html,Marks m){
  String[] rows=html.split("class=\"episode-list-data",-1);
  for(int i=1;i<rows.length;i++){
   String row=rows[i];int a=row.indexOf("data-raw=\"");if(a<0)continue;a+=10;int b=row.indexOf('"',a);if(b<0)continue;
   int n;try{n=Integer.parseInt(row.substring(a,b));}catch(NumberFormatException e){continue;}
   // Оценка — в том же теге, что и класс episode-poll (у серии без голосов её может не быть).
   int p=row.indexOf("episode-poll");int pe=p<0?-1:row.indexOf('>',p);
   if(pe>0){String cell=row.substring(p,pe);int q=cell.indexOf("data-raw=\"");if(q>=0){q+=10;int qe=cell.indexOf('"',q);try{double v=qe>q?Double.parseDouble(cell.substring(q,qe)):0;if(v>0)m.score.put(n,v);}catch(NumberFormatException ignored){}}}
   int end=row.indexOf("episode-aired");String head=end>0?row.substring(0,end):row;
   if(head.contains("icon-episode-type-bg\">Filler<"))m.filler.add(n);
   else if(head.contains("icon-episode-type-bg\">Recap<"))m.recap.add(n);
  }
  return rows.length-1;
 }

 // «Филлер», «Рекап» или пустая строка для серии с номером n.
 static String tag(Marks m,double n){
  if(m==null||n<=0||n!=Math.rint(n))return "";
  return m.filler.contains((int)n)?Lang.t("Филлер"):m.recap.contains((int)n)?Lang.t("Рекап"):"";
 }
 // Оценка серии по десятибалльной шкале (на MyAnimeList зрители ставят от 1 до 5) или 0.
 static double rating(Marks m,double n){
  if(m==null||n<=0||n!=Math.rint(n))return 0;
  Double v=m.score.get((int)n);return v!=null&&v>0?v*2:0;
 }
}
