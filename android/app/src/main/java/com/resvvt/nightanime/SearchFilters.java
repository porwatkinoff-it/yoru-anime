package com.resvvt.nightanime;
import android.app.Dialog;
import android.content.Context;
import android.view.*;
import android.widget.*;
import java.util.*;
import org.json.*;

// Фильтры поиска. Без текста их применяет сервер; вместе с текстом он chips не учитывает, поэтому найденное отбираем здесь.
final class SearchFilters {
 static final String[][] STATUSES={{"1","Онгоинг"},{"0","Завершён"}},KINDS={{"tv","ТВ-сериал"},{"movie","Фильм"},{"ona","ONA"},{"ova","OVA"},{"special","Спецвыпуск"}};
 static final String[] SEASONS={"Зима","Весна","Лето","Осень"};
 static final int[] GENRES={1,2,4,8,10,22,24,36,62,7,37,23,30,18,40,41,14,13,19,63,76,27,42,25,43,38,17,31,29,82,6,32,21,66,72,78,20,35};
 static final String[] GENRE_NAMES={"Экшен","Приключения","Комедия","Драма","Фэнтези","Романтика","Фантастика","Повседневность","Исекай","Детектив","Сверхъестественное","Школа","Спорт","Меха","Психологическое","Триллер","Ужасы","Исторический","Музыка","Ияшикей",
  "Выживание","Сёнен","Сейнен","Сёдзё","Дзёсей","Военное","Боевые искусства","Супер сила","Космос","Городское фэнтези","Демоны","Вампиры","Самураи","Махо-сёдзё","Реинкарнация","Путешествие во времени","Пародия","Гарем"};
 static final class Period{final String title;final int from,to;Period(String t,int f,int e){title=t;from=f;to=e;}}
 static final class Tag{final String title;final Runnable remove;Tag(String t,Runnable r){title=t;remove=r;}}

 String status="",season="";Period period;final Set<String> kinds=new TreeSet<>();final Set<Integer> genres=new TreeSet<>();
 SearchFilters copy(){SearchFilters f=new SearchFilters();f.status=status;f.season=season;f.period=period;f.kinds.addAll(kinds);f.genres.addAll(genres);return f;}
 boolean active(){return !status.isEmpty()||!season.isEmpty()||period!=null||!kinds.isEmpty()||!genres.isEmpty();}

 static int thisYear(){return Calendar.getInstance().get(Calendar.YEAR);}
 // С октября известен и зимний сезон следующего года.
 static List<Period> periods(){
  List<Period> out=new ArrayList<>();int last=thisYear()+(Calendar.getInstance().get(Calendar.MONTH)>=Calendar.OCTOBER?1:0);
  for(int y=last;y>=2010;y--)out.add(new Period(""+y,y,y));
  out.add(new Period(Lang.t("2000-е"),2000,2009));out.add(new Period(Lang.t("1990-е"),1990,1999));out.add(new Period(Lang.t("До 1990"),1900,1989));return out;
 }
 // Сезон бывает только у конкретного года: без него берём текущий, а с десятилетием сезон снимаем.
 void pickSeason(String s){season=season.equals(s)?"":s;if(!season.isEmpty()&&(period==null||period.from!=period.to)){int y=thisYear();period=new Period(""+y,y,y);}}
 void pickPeriod(Period p){period=isPeriod(p)?null:p;if(period==null||p.from!=p.to)season="";}
 boolean isPeriod(Period p){return period!=null&&period.from==p.from&&period.to==p.to;}
 private Set<String> kindCodes(){Set<String> k=new TreeSet<>(kinds);if(k.contains("special"))k.add("tv_special");return k;}
 private static String join(String by,Collection<?> c){StringBuilder b=new StringBuilder();for(Object o:c){if(b.length()>0)b.append(by);b.append(o);}return b.toString();}

 Map<String,String> params(){
  Map<String,String> p=new LinkedHashMap<>();List<String> chips=new ArrayList<>();
  if(!genres.isEmpty())chips.add("genre@="+join(",",genres));
  if(!kinds.isEmpty())chips.add("type="+join(",",kindCodes()));
  if(!season.isEmpty())p.put("season",season+" "+period.from);else if(period!=null)chips.add("yearseason="+period.from+"-"+period.to);
  if(!status.isEmpty())p.put("isAiring",status);
  if(!chips.isEmpty())p.put("chips",join(";",chips));
  return p;
 }
 boolean matches(JSONObject o){
  if(!status.isEmpty()&&!status.equals(""+o.optInt("isAiring")))return false;
  if(!kinds.isEmpty()&&!kindCodes().contains(o.optString("type")))return false;
  if(!season.isEmpty()){if(!o.optString("season").equals(season+" "+period.from))return false;}
  else if(period!=null&&(o.optInt("year")<period.from||o.optInt("year")>period.to))return false;
  Set<Integer> has=new HashSet<>();JSONArray g=o.optJSONArray("genres");if(g!=null)for(int i=0;i<g.length();i++)has.add(g.optJSONObject(i).optInt("id"));
  return has.containsAll(genres);
 }
 List<Tag> tags(){
  List<Tag> t=new ArrayList<>();
  for(String[] s:STATUSES)if(s[0].equals(status))t.add(new Tag(Lang.t(s[1]),()->status=""));
  for(String[] k:KINDS)if(kinds.contains(k[0]))t.add(new Tag(Lang.t(k[1]),()->kinds.remove(k[0])));
  if(!season.isEmpty())t.add(new Tag(Lang.t(season),()->season=""));
  if(period!=null)t.add(new Tag(period.title,()->{period=null;season="";}));
  for(int i=0;i<GENRES.length;i++){int id=GENRES[i];if(genres.contains(id))t.add(new Tag(Lang.t(GENRE_NAMES[i]),()->genres.remove(id)));}
  return t;
 }
 String title(){List<Tag> t=tags();return t.size()==1?t.get(0).title:Lang.t("По фильтрам");}

 // ───────────── Окно «Фильтры» ─────────────
 private interface Fill{void into(ViewGroup box);}
 static void open(MainActivity a,SearchFilters now,java.util.function.Consumer<SearchFilters> apply){
  SearchFilters[] d={now.copy()};
  Dialog dl=new Dialog(a,a.dialogTheme());
  LinearLayout col=a.column();col.setBackgroundColor(MainActivity.BG);
  col.setOnApplyWindowInsetsListener((v,in)->{v.setPadding(0,in.getSystemWindowInsetTop(),0,in.getSystemWindowInsetBottom());return in;});
  LinearLayout bar=a.row();bar.setPadding(a.side(),a.dp(10),a.side(),a.dp(6));bar.addView(a.bold(Lang.t("Фильтры"),22,MainActivity.TEXT),new LinearLayout.LayoutParams(0,-2,1));bar.addView(a.pill(Lang.t("Закрыть"),false,dl::dismiss));col.addView(bar);
  ScrollView sv=new ScrollView(a);LinearLayout body=a.column();body.setPadding(0,0,0,a.dp(16));sv.addView(body);col.addView(sv,new LinearLayout.LayoutParams(-1,0,1));
  List<Runnable> draws=new ArrayList<>();Runnable redraw=()->{for(Runnable r:draws)r.run();};
  Button reset=a.pill(Lang.t("Сбросить"),false,()->{d[0]=new SearchFilters();redraw.run();});
  section(a,body,Lang.t("Статус"),null,new Flow(a),draws,box->{for(String[] s:STATUSES)add(a,box,Lang.t(s[1]),d[0].status.equals(s[0]),()->d[0].status=d[0].status.equals(s[0])?"":s[0],redraw);});
  section(a,body,Lang.t("Тип"),null,new Flow(a),draws,box->{for(String[] k:KINDS)add(a,box,Lang.t(k[1]),d[0].kinds.contains(k[0]),()->{if(!d[0].kinds.remove(k[0]))d[0].kinds.add(k[0]);},redraw);});
  section(a,body,Lang.t("Сезон"),null,new Flow(a),draws,box->{for(String s:SEASONS)add(a,box,Lang.t(s),d[0].season.equals(s),()->d[0].pickSeason(s),redraw);});
  LinearLayout years=a.row();years.setPadding(a.side(),0,a.side(),0);
  section(a,body,Lang.t("Год"),null,years,draws,box->{for(Period p:periods())add(a,box,p.title,d[0].isPeriod(p),()->d[0].pickPeriod(p),redraw);});
  section(a,body,Lang.t("Жанры"),Lang.t("Если выбрать несколько, покажем аниме, где есть все сразу"),new Flow(a),draws,box->{for(int i=0;i<GENRES.length;i++){int id=GENRES[i];add(a,box,Lang.t(GENRE_NAMES[i]),d[0].genres.contains(id),()->{if(!d[0].genres.remove(id))d[0].genres.add(id);},redraw);}});
  draws.add(()->{reset.setEnabled(d[0].active());reset.setAlpha(d[0].active()?1:.5f);});
  LinearLayout foot=a.row();foot.setPadding(a.side(),a.dp(10),a.side(),a.dp(12));foot.addView(reset);
  LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(0,a.dp(a.tv?50:46),1);lp.leftMargin=a.dp(10);Button show=a.pill(Lang.t("Показать"),true,()->{dl.dismiss();apply.accept(d[0]);});foot.addView(show,lp);col.addView(foot);
  redraw.run();
  dl.setContentView(col);dl.show();if(dl.getWindow()!=null)dl.getWindow().setLayout(-1,-1);
  // Открываем ряд годов на выбранном.
  years.post(()->{for(int i=0;i<years.getChildCount();i++)if(years.getChildAt(i).isSelected())((HorizontalScrollView)years.getParent()).scrollTo(years.getChildAt(i).getLeft()-a.side(),0);});
 }
 private static void section(MainActivity a,LinearLayout body,String title,String note,ViewGroup box,List<Runnable> draws,Fill fill){
  TextView t=a.bold(title,17,MainActivity.TEXT);t.setPadding(a.side(),a.dp(18),a.side(),a.dp(note==null?10:4));body.addView(t);
  if(note!=null){TextView n=a.text(note,13,MainActivity.MUTED);n.setPadding(a.side(),0,a.side(),a.dp(10));body.addView(n);}
  if(box instanceof Flow){box.setPadding(a.side(),0,a.side(),0);body.addView(box,new LinearLayout.LayoutParams(-1,-2));}
  else{HorizontalScrollView h=new HorizontalScrollView(a);h.setHorizontalScrollBarEnabled(false);h.addView(box);body.addView(h);}
  // Перерисовка не должна сбивать фокус пульта: возвращаем его на тот же вариант.
  draws.add(()->{int at=box.indexOfChild(box.getFocusedChild());box.removeAllViews();fill.into(box);if(at>=0&&at<box.getChildCount())box.getChildAt(at).requestFocus();});
 }
 private static void add(MainActivity a,ViewGroup box,String title,boolean on,Runnable change,Runnable redraw){
  TextView c=a.chip(title,on,()->{change.run();redraw.run();});c.setSelected(on);
  ViewGroup.MarginLayoutParams lp=box instanceof Flow?new ViewGroup.MarginLayoutParams(-2,a.dp(38)):new LinearLayout.LayoutParams(-2,a.dp(38));if(!(box instanceof Flow))lp.rightMargin=a.dp(8);
  box.addView(c,lp);
 }
 // Варианты в строку с переносом.
 static final class Flow extends ViewGroup{
  private final int gap;
  Flow(Context c){super(c);gap=Math.round(8*c.getResources().getDisplayMetrics().density);}
  @Override protected void onMeasure(int ws,int hs){int w=MeasureSpec.getSize(ws);measureChildren(MeasureSpec.makeMeasureSpec(w-getPaddingLeft()-getPaddingRight(),MeasureSpec.AT_MOST),MeasureSpec.UNSPECIFIED);setMeasuredDimension(w,place(w,false));}
  @Override protected void onLayout(boolean changed,int l,int t,int r,int b){place(r-l,true);}
  private int place(int w,boolean lay){
   int x=getPaddingLeft(),y=getPaddingTop(),line=0;
   for(int i=0;i<getChildCount();i++){View v=getChildAt(i);int cw=v.getMeasuredWidth(),ch=v.getMeasuredHeight();
    if(x>getPaddingLeft()&&x+cw>w-getPaddingRight()){x=getPaddingLeft();y+=line+gap;line=0;}
    if(lay)v.layout(x,y,x+cw,y+ch);x+=cw+gap;line=Math.max(line,ch);}
   return y+line+getPaddingBottom();
  }
 }
}
