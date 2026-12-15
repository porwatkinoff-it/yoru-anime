package com.resvvt.nightanime;

import android.content.*;
import org.json.*;
import java.net.*;
import java.util.*;
import java.util.regex.*;

// Оценка IMDb на странице аниме. Её отдаёт seriesgraph.com (поиск по TMDB, на странице сериала — оценка IMDb
// и номер на MyAnimeList). Сопоставление проверяем, чтобы не показать оценку чужого сериала:
//  1) номер MyAnimeList у seriesgraph совпал с нашим;
//  2) или совпали название и год начала (One Piece, Hunter x Hunter 2011 — у них номера MAL нет);
//  3) или это продолжение: франшиза на Шикимори та же (на TMDB второй сезон — часть того же сериала).
// Ответ хранится неделю, «не нашли» — три дня. Спрашиваем только при открытии страницы аниме.
final class Imdb{
 private static final String SITE="https://seriesgraph.com";
 private static final Map<Integer,double[]> cache=new HashMap<>();   // malId → {оценка (0 — не нашли), время}
 private static final Set<Integer> loading=new HashSet<>();
 private Imdb(){}
 static final class Show{int mal,year;double vote;String name="";}

 static SharedPreferences prefs(Context c){return c.getSharedPreferences("imdb",Context.MODE_PRIVATE);}
 private static synchronized double[] entry(Context c,int mal){
  double[] v=cache.get(mal);if(v!=null)return v;
  String s=prefs(c).getString("m-"+mal,null);if(s==null)return null;
  try{JSONObject o=new JSONObject(s);v=new double[]{o.optDouble("v",0),o.optDouble("t",0)};cache.put(mal,v);return v;}catch(JSONException e){return null;}
 }
 // Оценка IMDb или 0, если её нет или ещё не загрузили.
 static double get(Context c,int mal){double[] v=mal>0?entry(c,mal):null;return v==null?0:v[0];}

 // Загружает оценку, если её нет или она устарела (в фоновом потоке). Возвращает оценку или 0.
 static double load(Context c,int mal){
  if(mal<=0)return 0;
  double[] old=entry(c,mal);
  if(old!=null&&System.currentTimeMillis()-old[1]<(old[0]>0?7:3)*86400000L)return old[0];
  synchronized(Imdb.class){if(!loading.add(mal))return get(c,mal);}
  try{
   Show s=find(mal);double v=s!=null&&s.vote>0?s.vote:0;long now=System.currentTimeMillis();
   synchronized(Imdb.class){cache.put(mal,new double[]{v,now});}
   prefs(c).edit().putString("m-"+mal,new JSONObject().put("v",v).put("t",now).toString()).apply();
   return v;
  }catch(Exception e){return get(c,mal);}   // сеть подвела — спросим в другой раз
  finally{synchronized(Imdb.class){loading.remove(mal);}}
 }

 private static String text(String url)throws Exception{
  HttpURLConnection x=(HttpURLConnection)new URL(url).openConnection();
  try{x.setConnectTimeout(15000);x.setReadTimeout(20000);x.setRequestProperty("User-Agent",Fillers.AGENT);
   if(x.getResponseCode()!=200)throw new java.io.IOException("HTTP "+x.getResponseCode());
   return Shikimori.read(x.getInputStream());
  }finally{x.disconnect();}
 }
 private static JSONObject anime(int id)throws Exception{return new JSONObject(Shikimori.get(Shikimori.SITE+"/api/animes/"+id));}

 static String norm(String s){return String.valueOf(s).toLowerCase(Locale.ROOT).replaceAll("\\(\\d{4}\\)\\s*$","").replaceAll("[^a-z0-9]+","");}
 // «Jujutsu Kaisen 2nd Season» → «Jujutsu Kaisen»: так TMDB находит сам сериал.
 static String base(String s){return s.replaceAll("(?i)\\s*(season\\s*\\d+|\\d+(st|nd|rd|th)\\s*season|part\\s*\\d+)\\s*$","").trim();}
 private static String first(Pattern p,String s){Matcher m=p.matcher(s);return m.find()?m.group(1):null;}
 private static final Pattern MAL=Pattern.compile("\"malInfo\":\\{\"malId\":(\\d+)"),VOTE=Pattern.compile("\"voteAverage\":([\\d.]+)"),
  YEAR=Pattern.compile("\"firstAirDate\":\"(\\d{4})"),NAME=Pattern.compile("\"name\":\"([^\"]+)\"");
 static Show show(String html){
  String s=html.replace("\\\"","\"");Show out=new Show();
  String m=first(MAL,s);out.mal=m==null?0:Integer.parseInt(m);
  int i=s.indexOf("\"showInfo\":{");String info=i<0?s:s.substring(i);
  String v=first(VOTE,info),y=first(YEAR,info),n=first(NAME,info);
  out.vote=v==null?0:Double.parseDouble(v);out.year=y==null?0:Integer.parseInt(y);out.name=n==null?"":n;
  return out;
 }

 // null — не нашли; исключение — сеть подвела.
 static Show find(int mal)throws Exception{
  JSONObject a=anime(mal);
  LinkedHashSet<String> names=new LinkedHashSet<>();JSONArray en=a.optJSONArray("english");
  if(en!=null)for(int i=0;i<en.length();i++)if(!en.optString(i).isEmpty()&&!en.isNull(i))names.add(en.optString(i));
  if(!a.optString("name").isEmpty())names.add(a.optString("name"));
  LinkedHashSet<String> queries=new LinkedHashSet<>();for(String n:names)if(!base(n).isEmpty())queries.add(base(n));
  LinkedHashSet<Integer> found=new LinkedHashSet<>();
  for(String q:queries){
   JSONArray r=new JSONObject(text(SITE+"/api/shows/search?searchTerm="+URLEncoder.encode(q,"UTF-8").replace("+","%20"))).optJSONArray("results");
   for(int i=0;r!=null&&i<Math.min(4,r.length());i++){JSONObject x=r.optJSONObject(i);if(x==null)continue;
    JSONArray cc=x.optJSONArray("origin_country");boolean jp="ja".equals(x.optString("original_language"));
    for(int k=0;!jp&&cc!=null&&k<cc.length();k++)jp="JP".equals(cc.optString(k));
    if(jp)found.add(x.optInt("id"));}
  }
  ArrayList<Show> pages=new ArrayList<>();int k=0;
  for(int id:found){if(k++>=3)break;Show p=show(text(SITE+"/show/"+id));if(p.mal==mal)return p;pages.add(p);}
  String aired=a.optString("aired_on");int year=aired.length()>=4?Integer.parseInt(aired.substring(0,4)):0;
  for(Show p:pages)if(p.year==year)for(String n:names)if(norm(n).equals(norm(p.name)))return p;
  String fr=a.optString("franchise");if(fr.isEmpty()||a.isNull("franchise"))return null;
  Show best=null;
  for(Show p:pages)if(p.mal>0&&(year==0||p.year<=year)&&fr.equals(anime(p.mal).optString("franchise"))&&(best==null||p.year>best.year))best=p;
  return best;
 }
}
