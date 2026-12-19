package com.resvvt.nightanime;
import android.app.*;
import android.os.*;
import android.content.*;
import android.graphics.*;
import android.graphics.drawable.*;
import android.view.*;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.widget.*;
import org.json.*;
import java.util.*;
import java.util.concurrent.*;

// Night Anime 2.0: главная с баннером и полками (Netflix), страница аниме с оценкой и жанрами (Кинопоиск),
// новые серии и расписание (Crunchyroll), загрузки для просмотра без интернета на телефоне.
// Один экран-контейнер: вкладки снизу на телефоне и сверху на ТВ, внутри — стек экранов с «Назад».
public class MainActivity extends Activity {
 // Цвета — роли из replica/design/tokens.json.
 // Тема берётся из настроек телефона; на телевизоре всегда «Ночь». Первое число в паре — «Ночь», второе — «День».
 static int BG,SURFACE,RAISED,TEXT,MUTED,ACCENT,ON_ACCENT,FRESH,SCORE_HIGH,SCORE_MID,SCORE_LOW,PROGRESS,DANGER,STROKE,TOP,BOTTOM,TABS,ROW,CARD,TRACK,BODY,RECAP;
 static boolean light;
 // Надписи поверх постера и страницы в читалке — на тёмном в обеих темах.
 static final int INK=0xff040508,ON_INK=0xfff2f5fb;
 static int pick(int night,int day){return light?day:night;}
 static void palette(boolean day){
  light=day;
  BG=pick(0xff040508,0xfff5f7fb);SURFACE=pick(0xff11151d,0xffe3e8f1);RAISED=pick(0xd91a1f29,0xf2ffffff);TEXT=pick(0xfff2f5fb,0xff121722);MUTED=pick(0xffa9afc2,0xff5a6175);
  ACCENT=pick(0xffedf4ff,0xff18233a);ON_ACCENT=pick(0xff0f1a2a,0xfff5f8ff);STROKE=pick(0x22ffffff,0x2218233a);
  FRESH=pick(0xffffcc80,0xff9a5200);SCORE_HIGH=pick(0xff6fdc8c,0xff1b7a3a);SCORE_MID=pick(0xffc9d1e0,0xff4d566b);SCORE_LOW=pick(0xffff8a80,0xffb93429);PROGRESS=pick(0xff7fb2ff,0xff2b68cf);DANGER=pick(0xffff8a80,0xffb93429);
  TOP=pick(0xff080a10,0xfffafbfe);BOTTOM=pick(0xff020203,0xffeef1f7);TABS=pick(0xf5080a10,0xf5fafbfe);ROW=pick(0x9911151d,0xe6ffffff);CARD=pick(0xff0f131b,0xffffffff);TRACK=pick(0x38ffffff,0x738a93a8);
  BODY=pick(0xe6f2f5fb,0xff2b3242);RECAP=pick(0xffaab9ff,0xff3a52b8);
 }
 static{palette(false);}
 boolean day(android.content.res.Configuration c){return !tv&&(c.uiMode&android.content.res.Configuration.UI_MODE_NIGHT_MASK)==android.content.res.Configuration.UI_MODE_NIGHT_NO;}
 void theme(android.content.res.Configuration c){
  palette(day(c));setTheme(light?android.R.style.Theme_Material_Light_NoActionBar:android.R.style.Theme_Material_NoActionBar);
  Window w=getWindow();w.setStatusBarColor(BG);w.setNavigationBarColor(BG);w.setBackgroundDrawable(new android.graphics.drawable.ColorDrawable(BG));
  w.getDecorView().setSystemUiVisibility(bars());
 }
 static void show(TextView v,String s){v.setText(s);v.setVisibility(s.isEmpty()?View.GONE:View.VISIBLE);}
 // Окно на весь экран поверх приложения: значки строки состояния того же цвета, что и под ним.
 static void fill(android.app.Dialog d){Window w=d.getWindow();if(w==null)return;w.setLayout(-1,-1);w.getDecorView().setSystemUiVisibility(bars());}
 static int bars(){
  int bars=View.SYSTEM_UI_FLAG_LAYOUT_STABLE;if(light)bars|=View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR|(Build.VERSION.SDK_INT>=26?View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR:0);
  return bars;
 }
 int dialogTheme(){return light?android.R.style.Theme_DeviceDefault_Light_NoActionBar:android.R.style.Theme_DeviceDefault_NoActionBar;}
 static final String CARD_FIELDS="id,titles,posterUrl,posterUrlSmall,typeTitle,year,myAnimeListScore,myAnimeListId,season,genres,isHentai";

 final ExecutorService io=Executors.newFixedThreadPool(4);
 final Handler handler=new Handler(Looper.getMainLooper());
 final android.util.LruCache<String,Bitmap> posters=new android.util.LruCache<String,Bitmap>(24*1024*1024){@Override protected int sizeOf(String k,Bitmap v){return v.getByteCount();}};
 SearchFilters filters=new SearchFilters();
 final Map<String,JSONArray> shelves=new HashMap<>();
 final Set<String> loadingShelves=new HashSet<>();
 final int heroPick=new Random().nextInt(5);

 boolean tv;
 int tab=0,generation=0;
 FrameLayout content;
 LinearLayout tabs;
 ScrollView scroll;

 // Стек экранов: как перерисовать экран и где он был прокручен — «Назад» возвращает туда же.
 static final class Entry{final Runnable show;int scrollY;int focusId;Entry(Runnable r){show=r;}}
 final ArrayList<Entry> stack=new ArrayList<>();

 // Страница аниме, которая сейчас открыта.
 JSONObject current;
 ArrayList<JSONObject> episodes;
 int autoPlay=0,autoNextAfter=0;
 Runnable ticker;boolean active;
 MangaUi manga;
 boolean libraryManga,downloadsManga;

 @Override public void onCreate(Bundle b){
  super.onCreate(b);shownWidthDp=getResources().getConfiguration().screenWidthDp;
  tv=getPackageManager().hasSystemFeature("android.software.leanback");
  Shikimori.listener=shikiListener;
  // Отладка: телефонная раскладка на приставке (проверка загрузок без телефона под рукой).
  // Отладочные параметры работают только в debug-сборке: Activity открыта для других приложений.
  boolean dev=BuildConfig.DEBUG;
  if(dev&&getIntent().getBooleanExtra("development_phone_layout",false))tv=false;
  if(dev&&getIntent().getBooleanExtra("development_tv_layout",false))tv=true;
  Downloads.testUrl=dev?getIntent().getStringExtra("development_download_url"):null;
  if(BuildConfig.DEBUG&&getIntent().getBooleanExtra("development_shiki_demo",false))Shikimori.demo=true;
  theme(getResources().getConfiguration());
  manga=new MangaUi(this);Manga.Comx.attach(this);
  shell();
  showTab(0);
  if(getIntent().getBooleanExtra("continue",false))continueWatching();
  if(getIntent().getBooleanExtra("downloads",false))showTab(3);
  // Отладка (только debug-сборка): две тестовые серии по ссылке development_download_url — проверка уведомления загрузок.
  if((getApplicationInfo().flags&android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE)!=0&&Downloads.testUrl!=null&&getIntent().getBooleanExtra("development_enqueue",false)){askNotifications();io.execute(()->{try{
   JSONObject series=new JSONObject().put("id",900000).put("title","Тестовое аниме"),tr=new JSONObject().put("id",1).put("type","voiceRu");
   for(int n=1;n<=2;n++){Downloads.enqueue(this,series,new JSONObject().put("id",900000+n).put("episodeFull",Lang.t("{} серия",n)).put("episodeInt",""+n),tr);DownloadService.ensure(this);}
   runOnUiThread(()->{DownloadService.ensure(this);showTab(3);});}catch(Exception e){runOnUiThread(()->alert(e.getMessage()));}});}
  FontCache.warm(this);
  io.execute(()->{State.checkNewEpisodes(this,3600*1000L);runOnUiThread(this::refreshIfHome);});
  if(dev&&getIntent().getBooleanExtra("development_test_subscriber",false))replaySubscriber();
  if(dev&&getIntent().hasExtra("development_test_video")){Intent test=new Intent(this,PlayerActivity.class);test.putStringArrayListExtra("urls",new ArrayList<>(Arrays.asList(getIntent().getStringExtra("development_test_video"))));test.putStringArrayListExtra("labels",new ArrayList<>(Arrays.asList("Тест ASS")));test.putExtra("subtitles",getIntent().getStringExtra("development_test_subtitles"));test.putExtra("title","Проверка русских ASS-субтитров");test.putExtra("key","subtitle-test-"+System.nanoTime());test.putExtra("hasNext",true);startActivity(test);}
 }

 // ───────────── Оформление ─────────────
 int dp(float x){return (int)(getResources().getDisplayMetrics().density*x+.5f);}
 GradientDrawable bg(int color,int radius){GradientDrawable g=new GradientDrawable();g.setColor(color);g.setCornerRadius(dp(radius));return g;}
 GradientDrawable bg(int color,int radius,int stroke,int strokeColor){GradientDrawable g=bg(color,radius);g.setStroke(dp(stroke),strokeColor);return g;}
 TextView text(String s,int size,int color){TextView t=new TextView(this);t.setText(Icons.of(s));t.setTextSize(size);t.setTextColor(color);return t;}
 TextView bold(String s,int size,int color){TextView t=text(s,size,color);t.setTypeface(Typeface.create("sans-serif",Typeface.BOLD));return t;}
 void gap(LinearLayout l,int n){l.addView(new View(this),new LinearLayout.LayoutParams(1,dp(n)));}
 LinearLayout column(){LinearLayout l=new LinearLayout(this);l.setOrientation(LinearLayout.VERTICAL);return l;}
 LinearLayout row(){LinearLayout l=new LinearLayout(this);l.setOrientation(LinearLayout.HORIZONTAL);l.setGravity(Gravity.CENTER_VERTICAL);return l;}
 int side(){return dp(tv?40:18);}
 // Кнопка-пилюля: основная — светлая, вторичная — стеклянная; на ТВ фокус подсвечивается и чуть увеличивает кнопку.
 Button pill(String title,boolean primary,Runnable click){
  Button b=new Button(this);b.setId(View.generateViewId());b.setDefaultFocusHighlightEnabled(false);b.setText(Icons.of(title));b.setTextSize(tv?16:15);b.setAllCaps(false);b.setStateListAnimator(null);
  b.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL));b.setPadding(dp(18),0,dp(18),0);b.setMinWidth(0);b.setMinimumWidth(0);
  b.setSingleLine(true);b.setEllipsize(android.text.TextUtils.TruncateAt.END);
  Runnable paint=()->{boolean lit=primary||b.isFocused()&&tv;b.setTextColor(lit?ON_ACCENT:TEXT);b.setBackground(b.isFocused()&&tv?bg(primary?0xffffffff:ACCENT,14,2,0xffffffff):primary?bg(ACCENT,14):bg(RAISED,14,1,STROKE));};
  paint.run();b.setOnFocusChangeListener((v,f)->{paint.run();if(f&&tv)unclip(v);v.animate().scaleX(f&&tv?1.05f:1).scaleY(f&&tv?1.05f:1).setDuration(130).start();});
  b.setOnClickListener(v->click.run());
  b.setLayoutParams(new LinearLayout.LayoutParams(-2,dp(tv?50:46)));
  return b;
 }
 // Квадратная кнопка с одним значком: без боковых отступов, иначе значок в неё не помещается.
 Button iconButton(String icon,String name,Runnable click){Button b=pill(icon,false,click);b.setTextSize(20);b.setPadding(0,0,0,0);b.setGravity(Gravity.CENTER);b.setContentDescription(name);return b;}
 TextView chip(String title,boolean selected,Runnable click){
  // На ТВ выбранный вариант обведён, а залит только тот, на котором фокус пульта — иначе их не отличить.
  TextView t=bold(title,14,selected&&!tv?ON_ACCENT:TEXT);t.setGravity(Gravity.CENTER);t.setPadding(dp(14),0,dp(14),0);t.setFocusable(true);t.setDefaultFocusHighlightEnabled(false);t.setClickable(true);
  Runnable paint=()->{boolean f=tv&&t.isFocused();t.setBackground(f||selected&&!tv?bg(ACCENT,999):selected?bg(RAISED,999,2,ACCENT):bg(RAISED,999,1,STROKE));t.setTextColor(f||selected&&!tv?ON_ACCENT:TEXT);};paint.run();
  t.setOnFocusChangeListener((v,f)->paint.run());
  t.setOnClickListener(v->click.run());return t;
 }
 int scoreColor(double s){return s>=8?SCORE_HIGH:s>=6.5?SCORE_MID:SCORE_LOW;}
 // Оценка Шикимори (она же MyAnimeList). Оценку Anime 365 не показываем: это та же оценка, только старее.
 double listScore(JSONObject item){return Shikimori.score(item.optInt("myAnimeListId"));}
 String scoreText(JSONObject item){double s=listScore(item);return s>0?String.format(Lang.locale(),"★ %.1f",s):"";}
 CharSequence meta(JSONObject item,String rest){return scores(item,rest,true);}
 // Оценка Шикимори, затем год или тип.
 CharSequence scores(JSONObject item,String rest,boolean always){
  android.text.SpannableStringBuilder b=new android.text.SpannableStringBuilder();
  double s=Shikimori.score(item.optInt("myAnimeListId"));
  if(s>0)scorePart(b,"Shiki",s);
  if(rest!=null&&!rest.isEmpty()){if(b.length()>0)b.append("  ");b.append(rest);}
  return b;
 }
 void scorePart(android.text.SpannableStringBuilder b,String label,double v){
  if(b.length()>0)b.append("  ");int st=b.length();b.append(label).append(' ');
  b.setSpan(new android.text.style.RelativeSizeSpan(.78f),st,b.length(),33);b.setSpan(new android.text.style.StyleSpan(Typeface.BOLD),st,b.length(),33);
  int vs=b.length();b.append(String.format(Lang.locale(),"%.1f",v));
  b.setSpan(new android.text.style.ForegroundColorSpan(scoreColor(v)),vs,b.length(),33);b.setSpan(new android.text.style.StyleSpan(Typeface.BOLD),vs,b.length(),33);
 }
 // Оценки Шикимори и 4K приходят позже карточек: надписи и значки перерисовываются по сигналу Shikimori.listener.
 // Записи старых экранов отбрасываются по номеру поколения, сигналы склеиваются в один раз за 300 мс.
 final ArrayList<Object[]> live=new ArrayList<>();
 void live(View v,Runnable paint){live.add(new Object[]{v,paint,generation});}
 final Runnable shikiPaint=()->{for(java.util.Iterator<Object[]> i=live.iterator();i.hasNext();){Object[] o=i.next();if((int)o[2]!=generation){i.remove();continue;}((Runnable)o[1]).run();}};
 void shikiChanged(){handler.removeCallbacks(shikiPaint);handler.postDelayed(shikiPaint,300);}
 TextView uhdBadge(int id){TextView u=bold("4K",10,ON_ACCENT);u.setPadding(dp(5),dp(1),dp(5),dp(1));u.setBackground(bg(ACCENT,5));Runnable p=()->u.setVisibility(Shikimori.hasUhd(id)?View.VISIBLE:View.GONE);p.run();live(u,p);Shikimori.wantUhd(this,id);return u;}
 static String genresText(JSONObject item,int max){JSONArray g=item.optJSONArray("genres");StringBuilder s=new StringBuilder();if(g!=null)for(int i=0;i<Math.min(max,g.length());i++){if(s.length()>0)s.append(" · ");s.append(Lang.server(g.optJSONObject(i).optString("title")));}return s.toString();}
 static String description(JSONObject item){JSONArray d=item.optJSONArray("descriptions");if(d==null||d.length()==0)return "";return d.optJSONObject(0).optString("value").replaceAll("\\[[^\\]]*\\]","").trim();}
 View progressLine(float value){
  FrameLayout f=new FrameLayout(this);f.setBackground(bg(TRACK,2));
  View fill=new View(this);fill.setBackground(bg(PROGRESS,2));f.addView(fill,new FrameLayout.LayoutParams(0,-1));
  f.addOnLayoutChangeListener((v,l,t,r,bm,ol,ot,or,ob)->{int w=Math.max(dp(3),(int)((r-l)*Math.min(1f,value)));if(fill.getLayoutParams().width!=w){fill.getLayoutParams().width=w;fill.post(fill::requestLayout);}});
  return f;
 }
 void poster(ImageView view,String url,int height){poster(view,url,null,height);}
 // Если маленький постер не загрузился, пробуем большой.
 void poster(ImageView view,String url,String fallback,int height){
  if(url==null||url.isEmpty()){if(fallback!=null&&!fallback.isEmpty())poster(view,fallback,null,height);return;}
  Bitmap cached=posters.get(url);
  if(cached!=null){view.setImageBitmap(cached);return;}
  view.setTag(url);
  io.execute(()->{Bitmap bitmap=null;try{bitmap=loadPoster(url,height);}catch(Exception ignored){}
   if(bitmap==null){if(fallback!=null&&!fallback.isEmpty()&&!fallback.equals(url))runOnUiThread(()->{if(url.equals(view.getTag()))poster(view,fallback,null,height);});return;}
   Bitmap b=bitmap;posters.put(url,b);runOnUiThread(()->{if(url.equals(view.getTag()))view.setImageBitmap(b);});});
 }
 static Bitmap decodePoster(byte[] data,int height){BitmapFactory.Options o=new BitmapFactory.Options();o.inJustDecodeBounds=true;BitmapFactory.decodeByteArray(data,0,data.length,o);int sample=1;while(o.outHeight/(sample*2)>=height)sample*=2;o=new BitmapFactory.Options();o.inSampleSize=sample;o.inPreferredConfig=Bitmap.Config.RGB_565;return BitmapFactory.decodeByteArray(data,0,data.length,o);}
 // Постеры хранятся и на диске: при следующем запуске их не нужно качать заново. Свежим файл считается 30 дней,
 // без сети годится и старый. Папка — не больше 40 МБ: раз за запуск удаляем самые старые файлы.
 static final java.util.concurrent.atomic.AtomicBoolean postersTrimmed=new java.util.concurrent.atomic.AtomicBoolean();
 Bitmap loadPoster(String url,int height)throws Exception{
  java.io.File dir=new java.io.File(getCacheDir(),"posters"),file=new java.io.File(dir,sha1(url));
  if(postersTrimmed.compareAndSet(false,true))trimPosters(dir);
  if(System.currentTimeMillis()-file.lastModified()<30L*24*3600*1000){Bitmap b=decodeFile(file,height);if(b!=null)return b;}
  byte[] data;try{data=Manga.download(url,4*1024*1024);}catch(Exception e){Bitmap old=decodeFile(file,height);if(old!=null)return old;throw e;}
  Bitmap b=decodePoster(data,height);
  // Пишем во временный файл и переименовываем: другой поток никогда не прочитает недописанный постер.
  if(b!=null)try{dir.mkdirs();java.io.File tmp=java.io.File.createTempFile("poster",".tmp",dir);try(java.io.FileOutputStream out=new java.io.FileOutputStream(tmp)){out.write(data);}if(!tmp.renameTo(file))tmp.delete();}catch(Exception ignored){}
  return b;
 }
 // Битый файл удаляется, чтобы постер скачался заново.
 static Bitmap decodeFile(java.io.File file,int height){if(!file.isFile())return null;try{Bitmap b=decodePoster(java.nio.file.Files.readAllBytes(file.toPath()),height);if(b!=null)return b;}catch(Exception ignored){}file.delete();return null;}
 static void trimPosters(java.io.File dir){java.io.File[] files=dir.listFiles();if(files==null)return;
  long now=System.currentTimeMillis(),total=0;long[] modified=new long[files.length];Integer[] order=new Integer[files.length];
  for(int i=0;i<files.length;i++){modified[i]=files[i].lastModified();order[i]=i;}
  Arrays.sort(order,(x,y)->Long.compare(modified[y],modified[x]));
  for(int i:order){java.io.File f=files[i];long age=now-modified[i];if(f.getName().endsWith(".tmp")?age>600000:age>90L*24*3600*1000||(total+=f.length())>40L*1024*1024)f.delete();}
 }
 static String sha1(String s){try{StringBuilder b=new StringBuilder();for(byte x:java.security.MessageDigest.getInstance("SHA-1").digest(s.getBytes("UTF-8")))b.append(Character.forDigit(x>>4&15,16)).append(Character.forDigit(x&15,16));return b.toString();}catch(Exception e){return Integer.toHexString(s.hashCode());}}
 // Размытый постер на фоне баннера и страницы аниме.
 View backdrop(JSONObject item,int height){
  ImageView v=new ImageView(this);v.setScaleType(ImageView.ScaleType.CENTER_CROP);v.setAlpha(.5f);
  if(Build.VERSION.SDK_INT>=31)v.setRenderEffect(RenderEffect.createBlurEffect(dp(24),dp(24),Shader.TileMode.CLAMP));
  poster(v,item.optString("posterUrlSmall",item.optString("posterUrl")),dp(220));
  // Размытие рисуется шире самой картинки — обрезаем его по рамке, чтобы не было полосы под баннером.
  FrameLayout clip=new FrameLayout(this);clip.setOutlineProvider(ViewOutlineProvider.BOUNDS);clip.setClipToOutline(true);clip.addView(v,new FrameLayout.LayoutParams(-1,-1));return clip;
 }
 // Элемент в фокусе увеличивается — родители не должны его обрезать, иначе края срезаются несимметрично.
 static void unclip(View v){for(android.view.ViewParent p=v.getParent();p instanceof ViewGroup;p=p.getParent()){ViewGroup g=(ViewGroup)p;g.setClipChildren(false);g.setClipToPadding(false);if(g instanceof ScrollView)break;}}
 View shade(){View v=new View(this);v.setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,new int[]{BG&0x33ffffff,BG&0xb3ffffff,BG}));return v;}

 // Значки вкладок: дом, лупа, сердце, загрузка, книга — простые линии в цвет подписи.
 static final class TabIcon extends View{
  final int kind;final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);final Path path=new Path();
  TabIcon(Context c,int kind,int color){super(c);this.kind=kind;paint.setColor(color);paint.setStyle(Paint.Style.STROKE);paint.setStrokeWidth(c.getResources().getDisplayMetrics().density*2);paint.setStrokeCap(Paint.Cap.ROUND);paint.setStrokeJoin(Paint.Join.ROUND);}
  @Override protected void onDraw(Canvas c){
   float w=getWidth(),h=getHeight();path.reset();
   if(kind==0){path.moveTo(w*.15f,h*.45f);path.lineTo(w*.5f,h*.15f);path.lineTo(w*.85f,h*.45f);path.moveTo(w*.25f,h*.38f);path.lineTo(w*.25f,h*.85f);path.lineTo(w*.75f,h*.85f);path.lineTo(w*.75f,h*.38f);}
   else if(kind==1){c.drawCircle(w*.44f,h*.44f,w*.27f,paint);path.moveTo(w*.64f,h*.64f);path.lineTo(w*.85f,h*.85f);}
   else if(kind==2){path.moveTo(w*.5f,h*.82f);path.cubicTo(w*.05f,h*.5f,w*.1f,h*.12f,w*.5f,h*.3f);path.cubicTo(w*.9f,h*.12f,w*.95f,h*.5f,w*.5f,h*.82f);}
   else if(kind==4){path.moveTo(w*.5f,h*.28f);path.cubicTo(w*.38f,h*.18f,w*.22f,h*.18f,w*.1f,h*.22f);path.lineTo(w*.1f,h*.8f);path.cubicTo(w*.22f,h*.76f,w*.38f,h*.76f,w*.5f,h*.86f);path.cubicTo(w*.62f,h*.76f,w*.78f,h*.76f,w*.9f,h*.8f);path.lineTo(w*.9f,h*.22f);path.cubicTo(w*.78f,h*.18f,w*.62f,h*.18f,w*.5f,h*.28f);path.lineTo(w*.5f,h*.86f);}
   else{path.moveTo(w*.5f,h*.15f);path.lineTo(w*.5f,h*.65f);path.moveTo(w*.3f,h*.47f);path.lineTo(w*.5f,h*.67f);path.lineTo(w*.7f,h*.47f);path.moveTo(w*.18f,h*.85f);path.lineTo(w*.82f,h*.85f);}
   c.drawPath(path,paint);
  }
 }

 // ───────────── Каркас и навигация ─────────────
 void shell(){
  LinearLayout root=column();root.setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,new int[]{TOP,BG,BOTTOM}));
  root.setOnApplyWindowInsetsListener((v,in)->{v.setPadding(0,in.getSystemWindowInsetTop(),0,in.getSystemWindowInsetBottom());return in;});
  tabs=row();
  content=new FrameLayout(this);
  if(tv){tabs.setPadding(side(),dp(18),side(),dp(6));root.addView(tabs,new LinearLayout.LayoutParams(-1,-2));root.addView(content,new LinearLayout.LayoutParams(-1,0,1));}
  else{root.addView(content,new LinearLayout.LayoutParams(-1,0,1));tabs.setBackgroundColor(TABS);tabs.setPadding(0,dp(4),0,dp(4));root.addView(tabs,new LinearLayout.LayoutParams(-1,dp(60)));}
  setContentView(root);
  renderTabs();
 }
 // Вкладки: id 0 — аниме, 1 — поиск аниме, 2 — «Моё», 3 — «Загрузки», 4 — манга.
 void renderTabs(){
  tabs.removeAllViews();
  int[] ids=tv?new int[]{0,4,1,2}:new int[]{0,4,2,3};
  String[] names=tv?new String[]{Lang.t("Аниме"),Lang.t("Манга"),Lang.t("Поиск"),Lang.t("Моё")}:new String[]{Lang.t("Аниме"),Lang.t("Манга"),Lang.t("Моё"),Lang.t("Загрузки")};
  int shown=!tv&&tab==1?0:tab;
  if(tv){
   TextView logo=bold("Yoru",24,TEXT);tabs.addView(logo,new LinearLayout.LayoutParams(-2,-2));
   View sp=new View(this);tabs.addView(sp,new LinearLayout.LayoutParams(dp(28),1));
   for(int i=0;i<names.length;i++){int n=ids[i];TextView t=chip(names[i],tab==n,()->showTab(n));LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-2,dp(42));lp.rightMargin=dp(10);tabs.addView(t,lp);}
   tabs.addView(new View(this),new LinearLayout.LayoutParams(0,1,1));
   if(available!=null){Updater.Release r=available;TextView u=chip(Lang.t("↑  Обновить до {}",r.version),true,()->offerUpdate(r));LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-2,dp(42));lp.rightMargin=dp(10);tabs.addView(u,lp);}
   TextView acc=chip(Lang.t("Аккаунты"),false,()->push(manga::accounts));tabs.addView(acc,new LinearLayout.LayoutParams(-2,dp(42)));
   return;
  }
  for(int i=0;i<names.length;i++){
   int n=ids[i];LinearLayout t=column();t.setGravity(Gravity.CENTER);t.setClickable(true);t.setFocusable(true);t.setContentDescription(names[i]);
   int color=shown==n?TEXT:MUTED;
   t.addView(new TabIcon(this,n,color),new LinearLayout.LayoutParams(dp(24),dp(24)));
   TextView label=text(names[i],11,color);label.setGravity(Gravity.CENTER);t.addView(label);
   t.setOnClickListener(v->{if(tab==n&&stack.size()>1){stack.subList(1,stack.size()).clear();stack.get(0).scrollY=0;generation++;stopTicker();stack.get(0).show.run();}else showTab(n);});
   tabs.addView(t,new LinearLayout.LayoutParams(0,-1,1));
  }
 }
 void showTab(int n){tab=n;stack.clear();renderTabs();push(n==0?this::homeScreen:n==1?this::searchScreen:n==2?this::libraryScreen:n==4?manga::home:this::downloadsScreen);}
 void push(Runnable screen){if(!stack.isEmpty()&&scroll!=null){Entry top=stack.get(stack.size()-1);top.scrollY=scroll.getScrollY();View f=getCurrentFocus();top.focusId=f==null?View.NO_ID:f.getId();}stack.add(new Entry(screen));generation++;stopTicker();screen.run();}
 void back(){if(stack.size()<=1){if(tab!=0){showTab(0);return;}finish();return;}stack.remove(stack.size()-1);generation++;stopTicker();Entry e=stack.get(stack.size()-1);e.show.run();restore(e);}
 // Ответ из фоновой задачи может прийти, когда Android уже пересоздал экран: рисовать на закрытом нельзя, io остановлен.
 void refresh(){if(stack.isEmpty()||isDestroyed())return;Entry e=stack.get(stack.size()-1);e.scrollY=scroll==null?0:scroll.getScrollY();View f=getCurrentFocus();e.focusId=f==null?View.NO_ID:f.getId();generation++;stopTicker();e.show.run();restore(e);}
 void restore(Entry e){ScrollView s=scroll;if(s!=null)s.post(()->s.scrollTo(0,e.scrollY));if(e.focusId!=View.NO_ID){View v=content.findViewById(e.focusId);if(v!=null)v.post(v::requestFocus);}}
 void refreshIfHome(){if(stack.size()==1&&tab==0)refresh();}
 // Новый экран: прокручиваемая колонка во всю высоту.
 LinearLayout page(){
  content.removeAllViews();current=null;
  scroll=new ScrollView(this);scroll.setFillViewport(true);scroll.setClipToPadding(false);
  if(tv){scroll.setVerticalFadingEdgeEnabled(true);scroll.setFadingEdgeLength(dp(40));}
  LinearLayout body=column();body.setClipChildren(false);body.setPadding(0,dp(tv?6:10),0,dp(24));
  scroll.addView(body);content.addView(scroll,new FrameLayout.LayoutParams(-1,-1));
  return body;
 }
 View header(String title,boolean backButton){
  LinearLayout h=row();h.setPadding(side(),0,side(),dp(4));
  if(backButton&&!tv){Button b=iconButton("‹",Lang.t("Назад"),this::back);h.addView(b,new LinearLayout.LayoutParams(dp(46),dp(46)));h.addView(new View(this),new LinearLayout.LayoutParams(dp(12),1));}
  h.addView(bold(title,tv?24:22,TEXT),new LinearLayout.LayoutParams(0,-2,1));
  return h;
 }
 // Опрос загрузок раз в секунду — только пока экран на виду и что-то качается или ждёт в очереди. Когда качать нечего,
 // опрос замирает: новая загрузка перерисовывает экран и запускает его заново, а при возвращении в приложение он проверяет всё ещё раз.
 void stopTicker(){if(ticker!=null)handler.removeCallbacks(ticker);ticker=null;}
 void startTicker(java.util.function.BooleanSupplier busy){stopTicker();ticker=new Runnable(){public void run(){if(ticker==this&&active&&busy.getAsBoolean())handler.postDelayed(this,1000);}};if(active)handler.postDelayed(ticker,1000);}
 // setText перерисовывает надпись даже без изменений, поэтому меняем текст, только если он другой.
 static void changeText(TextView view,CharSequence value){if(!android.text.TextUtils.equals(view.getText(),value))view.setText(Icons.of(value));}

 // ───────────── Карточки и полки ─────────────
 // Широкое окно (раскрытый складной телефон, планшет, свободное окно от 600 dp) — крупные постеры, как на iPad.
 boolean wide(){return !tv&&getResources().getConfiguration().screenWidthDp>=600;}
 int posterWidth(){return dp(tv?132:wide()?150:112);}
 // Высота карточки полки при нынешнем размере шрифта — для заглушек, чтобы полки не прыгали, когда придут постеры.
 int cardHeight(){View c=card(new JSONObject(),posterWidth(),-1," ",false);c.measure(View.MeasureSpec.UNSPECIFIED,View.MeasureSpec.UNSPECIFIED);return c.getMeasuredHeight();}
 View card(JSONObject item,int width,float progress,String caption,boolean resume){
  LinearLayout c=column();c.setId(View.generateViewId());c.setFocusable(true);c.setDefaultFocusHighlightEnabled(false);c.setClickable(true);c.setContentDescription(Api.title(item));c.setPadding(0,dp(4),0,dp(4));
  FrameLayout frame=new FrameLayout(this);frame.setBackground(bg(SURFACE,12));frame.setClipToOutline(true);
  ImageView img=new ImageView(this);img.setScaleType(ImageView.ScaleType.CENTER_CROP);frame.addView(img,new FrameLayout.LayoutParams(-1,-1));
  poster(img,item.optString("posterUrlSmall"),item.optString("posterUrl"),(int)(width*1.5f));
  State.withMal(this,item);int mal=item.optInt("myAnimeListId");
  LinearLayout tags=column();{FrameLayout.LayoutParams lp=new FrameLayout.LayoutParams(-2,-2,Gravity.TOP|Gravity.START);lp.setMargins(dp(6),dp(6),0,0);frame.addView(tags,lp);}
  if(State.hasNew(this,item.optInt("id"))){TextView n=bold(Lang.t("Новая серия"),10,ON_ACCENT);n.setPadding(dp(6),dp(2),dp(6),dp(2));n.setBackground(bg(FRESH,999));LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-2,-2);lp.setMargins(0,0,0,dp(4));tags.addView(n,lp);}
  // Вышло серий / всего у онгоинга (данные Шикимори).
  if(mal>0){Shikimori.want(this,mal);TextView n=bold("",10,ON_INK);n.setPadding(dp(6),dp(2),dp(6),dp(2));n.setBackground(bg(INK&0xd9ffffff,6));tags.addView(n,new LinearLayout.LayoutParams(-2,-2));
   Runnable show=()->{String t=Shikimori.airedText(mal);changeText(n,t);n.setVisibility(t.isEmpty()?View.GONE:View.VISIBLE);};show.run();live(n,show);}
  boolean dl=!tv&&hasDownload(item.optInt("id"));
  if(dl){TextView d=bold("↓",13,ON_INK);d.setGravity(Gravity.CENTER);d.setBackground(bg(INK&0xb3ffffff,999));FrameLayout.LayoutParams lp=new FrameLayout.LayoutParams(dp(22),dp(22),Gravity.TOP|Gravity.END);lp.setMargins(0,dp(6),dp(6),0);frame.addView(d,lp);}
  if(item.optInt("id")>0){FrameLayout.LayoutParams lp=new FrameLayout.LayoutParams(-2,-2,Gravity.TOP|Gravity.END);lp.setMargins(0,dp(9),dp(dl?32:6),0);frame.addView(uhdBadge(item.optInt("id")),lp);}
  if(progress>=0){FrameLayout.LayoutParams lp=new FrameLayout.LayoutParams(-1,dp(3),Gravity.BOTTOM);lp.setMargins(dp(8),0,dp(8),dp(8));frame.addView(progressLine(Math.max(.02f,progress)),lp);}
  View ring=new View(this);ring.setBackground(bg(0,12,2,0xffffffff));ring.setVisibility(View.INVISIBLE);frame.addView(ring,new FrameLayout.LayoutParams(-1,-1));
  c.addView(frame,new LinearLayout.LayoutParams(width,(int)(width*1.5f)));
  TextView name=bold(Api.title(item),13,TEXT);name.setMaxLines(2);name.setMinLines(2);name.setEllipsize(android.text.TextUtils.TruncateAt.END);name.setPadding(0,dp(5),0,0);
  c.addView(name,new LinearLayout.LayoutParams(width,-2));
  TextView m=text("",12,MUTED);m.setSingleLine(true);m.setEllipsize(android.text.TextUtils.TruncateAt.END);
  if(caption!=null)m.setText(caption);
  else{String rest=item.optInt("year")>0?""+item.optInt("year"):Lang.server(item.optString("typeTitle"));m.setText(scores(item,rest,false));if(mal>0&&Shikimori.score(mal)<=0){live(m,()->changeText(m,scores(item,rest,false)));}}
  c.addView(m,new LinearLayout.LayoutParams(width,-2));
  c.setOnFocusChangeListener((v,f)->{ring.setVisibility(f?View.VISIBLE:View.INVISIBLE);if(f&&tv)unclip(v);v.animate().scaleX(f&&tv?1.06f:1).scaleY(f&&tv?1.06f:1).setDuration(130).start();if(f&&tv)scrollIntoView(v);});
  c.setOnClickListener(v->openDetail(item,resume));
  if(mal>0){Runnable mk=()->applyMark(c,frame,shikiMark(Shikimori.rate(this,item)));mk.run();live(c,mk);}
  return c;
 }
 // ───────────── Плитки со статусом ─────────────
 // Как на Шикимори: карточка подкрашена цветом статуса, в углу постера — уголок со значком.
 // Аниме — статус в списке Шикимори, манга — папка закладок MangaLib (Manga.Marks).
 static final class Mark{final int color;final String icon,title;Mark(int color,String icon,String title){this.color=color;this.icon=icon;this.title=title;}}
 static Mark shikiMark(Shikimori.Rate r){
  if(r==null||r.status==null)return null;String t=Lang.t("Шикимори: {}",Shikimori.statusTitle(r.status));
  switch(r.status){case "completed":return new Mark(0xff3fa043,"check",t);case "watching":return new Mark(0xff6b5ce7,"play",t);case "rewatching":return new Mark(0xff6b5ce7,"repeat",t);
   case "planned":return new Mark(0xff2f86d6,"clock",t);case "on_hold":return new Mark(0xfff0932b,"pause",t);case "dropped":return new Mark(0xffe0453a,"cross",t);default:return null;}
 }
 static int blend(int a,int b,float t){int r=(int)(((a>>16)&255)*t+((b>>16)&255)*(1-t)),g=(int)(((a>>8)&255)*t+((b>>8)&255)*(1-t)),bl=(int)((a&255)*t+(b&255)*(1-t));return 0xff000000|(r<<16)|(g<<8)|bl;}
 // Подложка чуть шире карточки (рисуется за её краями), поэтому раскладка сетки и полок не меняется.
 void applyMark(LinearLayout card,FrameLayout frame,Mark m){
  View old=frame.findViewWithTag("st-mark");if(old!=null)frame.removeView(old);
  if(m==null){card.setBackground(null);return;}
  card.setBackground(new android.graphics.drawable.InsetDrawable(bg(blend(m.color,CARD,light?0.2f:0.34f),16),-dp(6),-dp(2),-dp(6),-dp(2)));
  StatusCorner s=new StatusCorner(this,m.color,m.icon);s.setTag("st-mark");s.setContentDescription(m.title);
  frame.addView(s,Math.max(0,frame.getChildCount()-1),new FrameLayout.LayoutParams(dp(38),dp(38),Gravity.BOTTOM|Gravity.END));
 }
 static final class StatusCorner extends View{
  final int color;final String icon;final android.graphics.Paint p=new android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG);final android.graphics.Path path=new android.graphics.Path();
  StatusCorner(Context c,int color,String icon){super(c);this.color=color;this.icon=icon;}
  @Override protected void onDraw(android.graphics.Canvas c){
   float w=getWidth(),h=getHeight(),s=w*0.3f,x=w*0.73f,y=h*0.73f;
   path.reset();path.moveTo(w,0);path.lineTo(w,h);path.lineTo(0,h);path.close();p.setStyle(android.graphics.Paint.Style.FILL);p.setColor(color);c.drawPath(path,p);
   p.setColor(0xffffffff);p.setStrokeWidth(w*0.075f);p.setStrokeCap(android.graphics.Paint.Cap.ROUND);p.setStrokeJoin(android.graphics.Paint.Join.ROUND);path.reset();
   android.graphics.Paint.Style stroke=android.graphics.Paint.Style.STROKE,fill=android.graphics.Paint.Style.FILL;
   switch(icon){
    case "check":p.setStyle(stroke);path.moveTo(x-s/2,y);path.lineTo(x-s/8,y+s*0.38f);path.lineTo(x+s/2,y-s*0.42f);c.drawPath(path,p);break;
    case "play":p.setStyle(fill);path.moveTo(x-s*0.38f,y-s/2);path.lineTo(x-s*0.38f,y+s/2);path.lineTo(x+s/2,y);path.close();c.drawPath(path,p);break;
    case "pause":p.setStyle(fill);c.drawRect(x-s*0.42f,y-s/2,x-s*0.12f,y+s/2,p);c.drawRect(x+s*0.12f,y-s/2,x+s*0.42f,y+s/2,p);break;
    case "cross":p.setStyle(stroke);c.drawLine(x-s*0.42f,y-s*0.42f,x+s*0.42f,y+s*0.42f,p);c.drawLine(x+s*0.42f,y-s*0.42f,x-s*0.42f,y+s*0.42f,p);break;
    case "clock":p.setStyle(stroke);c.drawCircle(x,y,s*0.52f,p);c.drawLine(x,y,x,y-s*0.3f,p);c.drawLine(x,y,x+s*0.22f,y+s*0.12f,p);break;
    case "repeat":p.setStyle(stroke);c.drawArc(new android.graphics.RectF(x-s/2,y-s/2,x+s/2,y+s/2),-60,300,false,p);c.drawLine(x+s*0.25f,y-s*0.43f,x+s*0.52f,y-s*0.5f,p);c.drawLine(x+s*0.25f,y-s*0.43f,x+s*0.32f,y-s*0.15f,p);break;
    case "heart":p.setStyle(fill);path.moveTo(x,y+s*0.5f);path.cubicTo(x-s*0.9f,y-s*0.05f,x-s*0.35f,y-s*0.75f,x,y-s*0.25f);path.cubicTo(x+s*0.35f,y-s*0.75f,x+s*0.9f,y-s*0.05f,x,y+s*0.5f);c.drawPath(path,p);break;
    default:p.setStyle(fill);path.moveTo(x-s*0.38f,y-s/2);path.lineTo(x+s*0.38f,y-s/2);path.lineTo(x+s*0.38f,y+s/2);path.lineTo(x,y+s*0.2f);path.lineTo(x-s*0.38f,y+s/2);path.close();c.drawPath(path,p);
   }
  }
 }
 // На ТВ держим полку с фокусом в верхней трети экрана — видно и её, и следующую.
 // Длинный блок (список серий) на экран не влезает — тогда держим в верхней трети сам элемент.
 void scrollIntoView(View v){ScrollView s=scroll;if(s==null)return;ViewGroup body=(ViewGroup)s.getChildAt(0);View shelf=v;while(shelf.getParent() instanceof View&&shelf.getParent()!=body)shelf=(View)shelf.getParent();int top=shelf.getTop()-dp(10);
  if(shelf.getHeight()>s.getHeight()*0.6f&&shelf!=v){android.graphics.Rect r=new android.graphics.Rect();v.getDrawingRect(r);body.offsetDescendantRectToMyCoords(v,r);top=r.top-s.getHeight()/3;}
  int t=top;s.post(()->s.smoothScrollTo(0,Math.max(0,t)));}
 LinearLayout shelf(LinearLayout body,String title,Runnable more){
  LinearLayout box=column();box.setClipChildren(false);box.setClipToPadding(false);
  LinearLayout h=row();h.setPadding(side(),0,side(),dp(8));
  h.addView(bold(title,tv?20:19,TEXT),new LinearLayout.LayoutParams(0,-2,1));
  if(more!=null&&!tv){TextView all=bold(Lang.t("Все"),14,MUTED);all.setPadding(dp(10),dp(6),0,dp(6));all.setOnClickListener(v->more.run());h.addView(all);}
  box.addView(h);
  HorizontalScrollView hs=new HorizontalScrollView(this);hs.setHorizontalScrollBarEnabled(false);hs.setClipChildren(false);hs.setClipToPadding(false);
  LinearLayout items=row();items.setGravity(Gravity.TOP);items.setClipChildren(false);items.setPadding(side(),dp(tv?6:0),side(),dp(tv?6:0));
  hs.addView(items);box.addView(hs);
  LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-1,-2);lp.bottomMargin=dp(tv?18:24);body.addView(box,lp);
  return items;
 }
 // Фокус не уходит из полки вбок: «вправо» на последней плитке и «влево» на первой остаются на месте.
 void addCard(LinearLayout items,View card){
  if(items.getChildCount()>0)items.getChildAt(items.getChildCount()-1).setNextFocusRightId(View.NO_ID);else card.setNextFocusLeftId(card.getId());
  card.setNextFocusRightId(card.getId());
  LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-2,-2);lp.rightMargin=dp(12);items.addView(card,lp);
 }
 void fillShelf(LinearLayout items,JSONArray a,int exclude){int w=posterWidth();for(int i=0;i<a.length();i++){JSONObject o=a.optJSONObject(i);if(o!=null&&o.optInt("id")!=exclude)addCard(items,card(o,w,-1,null,false));}}
 // Полка с сайта: грузится один раз и живёт в памяти до перезапуска приложения.
 void remoteShelf(LinearLayout body,String title,Map<String,String> params,int exclude){
  String key=params.toString();
  LinearLayout items=shelf(body,title,()->push(()->gridScreen(title,params)));
  View box=(View)items.getParent().getParent();
  JSONArray cached=shelves.get(key);
  if(cached!=null){if(cached.length()==0)box.setVisibility(View.GONE);fillShelf(items,cached,exclude);return;}
  int h=cardHeight();for(int i=0;i<5;i++){FrameLayout s=new FrameLayout(this);View p=new View(this);p.setBackground(bg(SURFACE,12));FrameLayout.LayoutParams pp=new FrameLayout.LayoutParams(-1,(int)(posterWidth()*1.5f));pp.topMargin=dp(4);s.addView(p,pp);LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(posterWidth(),h);lp.rightMargin=dp(12);items.addView(s,lp);}
  int gen=generation;
  loadShelf(params,a->{if(gen!=generation)return;items.removeAllViews();if(a==null||a.length()==0){box.setVisibility(View.GONE);return;}fillShelf(items,a,exclude);});
 }
 interface Done{void run(JSONArray a);}
 void loadShelf(Map<String,String> params,Done done){
  String key=params.toString();
  JSONArray cached=shelves.get(key);if(cached!=null){done.run(cached);return;}
  io.execute(()->{try{JSONArray a=fetch(params,0,tv?16:24);runOnUiThread(()->{shelves.put(key,a);done.run(a);});}catch(Exception e){runOnUiThread(()->done.run(null));}});
 }
 JSONArray fetch(Map<String,String> params,int offset,int limit)throws Exception{
  Map<String,String> p=new LinkedHashMap<>(params);p.put("limit",""+limit);p.put("offset",""+offset);p.put("isActive","1");if(!p.containsKey("fields"))p.put("fields",CARD_FIELDS);
  // Сервер больше не понимает genres= и отдаёт общий список; жанры работают только через chips (все сразу, «и»).
  String genres=p.remove("genres");if(genres!=null)p.put("chips","genre@="+genres+(p.containsKey("chips")?";"+p.get("chips"):""));
  JSONArray a=(JSONArray)Api.get(this,"series",p,false),out=new JSONArray();
  for(int i=0;i<a.length();i++){JSONObject o=a.optJSONObject(i);if(o!=null&&o.optInt("isHentai")==0)out.put(o);}
  return out;
 }
 static Map<String,String> airing(){return Api.params("isAiring","1","fields",CARD_FIELDS+",descriptions");}
 static int year(){return Calendar.getInstance().get(Calendar.YEAR);}

 // ───────────── Главная ─────────────
 void homeScreen(){
  LinearLayout body=page();
  if(!tv){
   LinearLayout top=row();top.setPadding(side(),dp(4),side(),dp(8));
   top.addView(bold("Yoru",24,TEXT),new LinearLayout.LayoutParams(0,-2,1));
   Button acc=pill(Lang.t("Аккаунты"),false,()->push(manga::accounts));top.addView(acc);
   body.addView(top);
  }
  FrameLayout hero=new FrameLayout(this);body.addView(hero,new LinearLayout.LayoutParams(-1,-2));
  // Пока подборка грузится, держим место под баннер — чтобы полки ниже не прыгали.
  if(tv&&!shelves.containsKey(airing().toString())){View skeleton=new View(this);skeleton.setBackground(bg(SURFACE,16));FrameLayout.LayoutParams sk=tv?new FrameLayout.LayoutParams(dp(170),dp(255),Gravity.START|Gravity.CENTER_VERTICAL):new FrameLayout.LayoutParams(dp(196),dp(294),Gravity.CENTER);if(tv)sk.leftMargin=side();FrameLayout box=new FrameLayout(this);box.addView(skeleton,sk);hero.addView(box,new FrameLayout.LayoutParams(-1,dp(tv?300:540)));}
  int gen=generation;
  loadShelf(airing(),a->{if(gen!=generation)return;hero(hero,a);});
  LinearLayout links=row();links.setPadding(side(),dp(tv?4:14),side(),dp(18));
  links.addView(pill(Lang.t("Расписание"),false,()->push(this::scheduleScreen)));
  View sp=new View(this);links.addView(sp,new LinearLayout.LayoutParams(dp(10),1));
  links.addView(pill(Lang.t("Онгоинги"),false,()->push(()->gridScreen(Lang.t("Сейчас выходят"),airing()))));
  if(!tv){links.addView(new View(this),new LinearLayout.LayoutParams(dp(10),1));links.addView(pill(Lang.t("Поиск"),false,()->showTab(1)));}
  body.addView(links);
  // «Продолжить просмотр» — как у Netflix: постер с полоской прогресса, нажатие сразу запускает серию.
  JSONArray history=State.list(this,"history");
  ArrayList<JSONObject> cont=new ArrayList<>();
  for(int i=0;i<history.length()&&cont.size()<15;i++){JSONObject o=history.optJSONObject(i);if(o!=null&&State.episodes(this).getInt("last-"+o.optInt("id"),0)!=0&&!State.finished(this,o.optInt("id")))cont.add(o);}
  // Для аниме, страницу которого на этом устройстве ещё не открывали, список серий подгружается в фоне.
  ArrayList<Integer> unknown=new ArrayList<>();for(int i=0;i<history.length()&&unknown.size()<20;i++){JSONObject o=history.optJSONObject(i);int sid=o==null?0:o.optInt("id");if(sid!=0&&State.episodes(this).getInt("last-"+sid,0)!=0&&!State.knows(this,sid)&&System.currentTimeMillis()-unknownTried.getOrDefault(sid,0L)>3600000)unknown.add(sid);}
  if(!unknown.isEmpty())io.execute(()->{boolean changed=false;for(int sid:unknown){try{boolean was=State.finished(this,sid);JSONObject d=(JSONObject)Api.get(this,"series/"+sid,Api.params(),false);JSONArray eps=d.optJSONArray("episodes");ArrayList<JSONObject> es=new ArrayList<>();if(eps!=null)for(int i=0;i<eps.length();i++)es.add(eps.getJSONObject(i));State.rememberEpisodes(this,sid,es);changed|=was!=State.finished(this,sid);}catch(Exception e){unknownTried.put(sid,System.currentTimeMillis());}}if(changed)runOnUiThread(this::refreshIfHome);});
  if(!cont.isEmpty()){LinearLayout items=shelf(body,Lang.t("Продолжить просмотр"),null);for(JSONObject o:cont){int last=State.episodes(this).getInt("last-"+o.optInt("id"),0);addCard(items,card(o,posterWidth(),State.fraction(this,last),lastEpisodeTitle(o),false));}}
  JSONArray fav=State.list(this,"favorites");
  ArrayList<JSONObject> fresh=new ArrayList<>();for(int i=0;i<fav.length();i++){JSONObject o=fav.optJSONObject(i);if(o!=null&&State.hasNew(this,o.optInt("id")))fresh.add(o);}
  if(!fresh.isEmpty()){LinearLayout items=shelf(body,Lang.t("Новые серии в избранном"),null);for(JSONObject o:fresh)addCard(items,card(o,posterWidth(),-1,null,false));}
  remoteShelf(body,Lang.t("Сейчас выходят"),airing(),0);
  if(fav.length()>0){LinearLayout items=shelf(body,Lang.t("Мой список"),()->showTab(2));fillShelf(items,fav,0);}
  int y=year();
  remoteShelf(body,Lang.t("Лучшее {} года",y),Api.params("year",""+y),0);
  remoteShelf(body,Lang.t("Фильмы"),Api.params("type","movie"),0);
  remoteShelf(body,Lang.t("Экшен"),Api.params("genres","1"),0);
  remoteShelf(body,Lang.t("Романтика"),Api.params("genres","22"),0);
  remoteShelf(body,Lang.t("Лучшее {} года",(y-1)),Api.params("year",""+(y-1)),0);
  remoteShelf(body,Lang.t("Комедия"),Api.params("genres","4"),0);
  remoteShelf(body,Lang.t("Исекай"),Api.params("genres","62"),0);
  remoteShelf(body,Lang.t("Повседневность"),Api.params("genres","36"),0);
  remoteShelf(body,Lang.t("Фэнтези"),Api.params("genres","10"),0);
  remoteShelf(body,Lang.t("Детективы"),Api.params("genres","7"),0);
 }
 String lastEpisodeTitle(JSONObject item){try{SharedPreferences lp=State.lastPlay(this);JSONObject ep=new JSONObject(lp.getString("episode","{}"));if(ep.optInt("id")==State.episodes(this).getInt("last-"+item.optInt("id"),0))return Lang.episode(ep);}catch(Exception ignored){}
  String saved=State.lastTitle(this,item.optInt("id"));return !saved.isEmpty()?Lang.server(saved):item.optInt("year")>0?""+item.optInt("year"):Lang.server(item.optString("typeTitle"));}
 // Баннер: одно из лучших аниме, которые сейчас выходят.
 void hero(FrameLayout hero,JSONArray a){
  hero.removeAllViews();
  if(a==null||a.length()==0){
   LinearLayout box=column();box.setGravity(Gravity.CENTER);box.setPadding(side(),dp(40),side(),dp(20));
   box.addView(bold(a==null?Lang.t("Нет связи с Anime 365"):Lang.t("Пока ничего не выходит"),18,TEXT));
   gap(box,8);box.addView(text(a==null?Lang.t("Проверьте интернет. Скачанные серии доступны во вкладке «Загрузки»."):"",14,MUTED));gap(box,14);
   LinearLayout r=row();r.setGravity(Gravity.CENTER);Button retry=pill(Lang.t("Повторить"),true,()->{shelves.remove(airing().toString());refresh();});r.addView(retry);
   if(!tv){r.addView(new View(this),new LinearLayout.LayoutParams(dp(10),1));r.addView(pill(Lang.t("Мои загрузки"),false,()->showTab(3)));}
   box.addView(r);hero.addView(box);if(tv)retry.post(retry::requestFocus);return;
  }
  if(!tv)return; // на телефоне баннера нет — только сообщение об ошибке выше
  JSONObject item=a.optJSONObject(Math.min(heroPick,a.length()-1));
  boolean started=State.episodes(this).getInt("last-"+item.optInt("id"),0)!=0;
  // Широкое окно (раскрытый складной телефон, планшет) — обложка слева и описание справа, как на ТВ.
  boolean sideBySide=tv||wide();int height=dp(tv?300:wide()?400:540);
  hero.addView(backdrop(item,height),new FrameLayout.LayoutParams(-1,height));
  hero.addView(shade(),new FrameLayout.LayoutParams(-1,height));
  ImageView cover=new ImageView(this);cover.setScaleType(ImageView.ScaleType.CENTER_CROP);cover.setBackground(bg(SURFACE,16));cover.setClipToOutline(true);cover.setElevation(dp(10));
  poster(cover,item.optString("posterUrl",item.optString("posterUrlSmall")),dp(300));
  TextView title=bold(Api.title(item),tv?28:22,TEXT);title.setMaxLines(2);title.setEllipsize(android.text.TextUtils.TruncateAt.END);
  TextView metaLine=text("",13,MUTED);metaLine.setSingleLine(true);metaLine.setText(meta(item,join(Lang.server(item.optString("typeTitle")),item.optInt("year")>0?""+item.optInt("year"):"",genresText(item,2))));
  Button play=pill(started?Lang.t("▶  Продолжить"):Lang.t("▶  Смотреть"),true,()->openDetail(item,false));
  Button list=pill(isFavorite(item)?Lang.t("✓  В списке"):Lang.t("＋  Мой список"),false,null);
  list.setOnClickListener(v->{toggleFavorite(item);list.setText(Icons.of(isFavorite(item)?Lang.t("✓  В списке"):Lang.t("＋  Мой список")));});
  cover.setOnClickListener(v->openDetail(item,false));
  if(sideBySide){
   LinearLayout r=row();r.setGravity(Gravity.CENTER_VERTICAL);r.setPadding(side(),dp(10),side(),dp(10));
   r.addView(cover,new LinearLayout.LayoutParams(dp(170),dp(255)));
   LinearLayout info=column();info.setPadding(dp(28),0,0,0);
   info.addView(title);gap(info,6);info.addView(metaLine);gap(info,10);
   TextView d=text(description(item),15,BODY);d.setMaxLines(3);d.setEllipsize(android.text.TextUtils.TruncateAt.END);d.setLineSpacing(0,1.15f);info.addView(d,new LinearLayout.LayoutParams(tv?dp(620):-1,-2));
   gap(info,16);LinearLayout buttons=row();buttons.addView(play);buttons.addView(new View(this),new LinearLayout.LayoutParams(dp(12),1));buttons.addView(list);info.addView(buttons);
   r.addView(info,new LinearLayout.LayoutParams(0,-2,1));
   hero.addView(r,new FrameLayout.LayoutParams(-1,height));
   if(tv)play.post(play::requestFocus);
  }else{
   LinearLayout col=column();col.setGravity(Gravity.CENTER_HORIZONTAL|Gravity.BOTTOM);col.setPadding(side(),0,side(),dp(8));
   col.addView(cover,new LinearLayout.LayoutParams(dp(196),dp(294)));gap(col,14);
   title.setGravity(Gravity.CENTER);col.addView(title);gap(col,6);metaLine.setGravity(Gravity.CENTER);col.addView(metaLine);gap(col,14);
   LinearLayout buttons=row();buttons.setGravity(Gravity.CENTER);play.setMinWidth(dp(140));list.setMinWidth(dp(140));buttons.addView(play);buttons.addView(new View(this),new LinearLayout.LayoutParams(dp(10),1));buttons.addView(list);col.addView(buttons);
   hero.addView(col,new FrameLayout.LayoutParams(-1,height));
  }
 }
 static String join(String... parts){StringBuilder s=new StringBuilder();for(String p:parts)if(p!=null&&!p.isEmpty()){if(s.length()>0)s.append(" · ");s.append(p);}return s.toString();}

 // ───────────── Сетка (поиск, «Все», «Моё») ─────────────
 int columns(){int w=getResources().getDisplayMetrics().widthPixels-2*side();return Math.max(3,(w+dp(12))/(posterWidth()+dp(12)));}
 int gridCardWidth(){int w=getResources().getDisplayMetrics().widthPixels-2*side(),n=columns();return (w-dp(12)*(n-1))/n;}
 // Сетка, к которой можно дописывать карточки (подгрузка следующей страницы).
 final class Grid{final LinearLayout box;LinearLayout row;int count;Grid(LinearLayout parent){box=column();box.setClipChildren(false);box.setPadding(side(),0,side(),0);parent.addView(box);}
  void add(JSONObject item){int n=columns();if(count%n==0){row=row();row.setGravity(Gravity.TOP);row.setClipChildren(false);LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-1,-2);lp.bottomMargin=dp(16);box.addView(row,lp);}
   View c=card(item,gridCardWidth(),-1,null,false);LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-2,-2);if(count%n!=n-1)lp.rightMargin=dp(12);row.addView(c,lp);count++;}
  void clear(){box.removeAllViews();count=0;}}
 void gridScreen(String title,Map<String,String> params){
  LinearLayout body=page();body.addView(header(title,true));gap(body,10);
  Grid grid=new Grid(body);TextView status=text(Lang.t("Загрузка…"),14,MUTED);status.setPadding(side(),dp(8),side(),0);body.addView(status);
  JSONArray cached=shelves.get(params.toString());
  int[] offset={0};boolean[] busy={false},end={false};int gen=generation;
  Runnable more=new Runnable(){public void run(){if(busy[0]||end[0])return;busy[0]=true;int start=offset[0];
   io.execute(()->{try{JSONArray a=fetch(params,start,24);runOnUiThread(()->{if(gen!=generation)return;for(int i=0;i<a.length();i++)grid.add(a.optJSONObject(i));offset[0]+=24;end[0]=a.length()<24;busy[0]=false;status.setText(grid.count==0?Lang.t("Ничего не нашлось"):end[0]?"":"");});}
    catch(Exception e){runOnUiThread(()->{busy[0]=false;status.setText(e.getMessage());});}});}};
  more.run();
  scroll.setOnScrollChangeListener((v,x,y,ox,oy)->{if(y+v.getHeight()>body.getHeight()-dp(600))more.run();});
  if(cached!=null)status.setText("");
 }
 void searchScreen(){
  LinearLayout body=page();body.addView(header(Lang.t("Поиск"),false));gap(body,8);
  EditText search=new EditText(this);search.setId(View.generateViewId());search.setTextSize(17);search.setSingleLine(true);search.setTextColor(TEXT);search.setHintTextColor(MUTED);search.setHint(Lang.t("Аниме, манга, комиксы"));
  search.setBackground(bg(RAISED,14,1,STROKE));search.setPadding(dp(16),0,dp(16),0);search.setImeOptions(EditorInfo.IME_ACTION_SEARCH);
  if(tv){search.setShowSoftInputOnFocus(false);search.setOnClickListener(v->openKeyboard(search));search.setOnKeyListener((v,k,e)->{if(k==KeyEvent.KEYCODE_DPAD_CENTER||k==KeyEvent.KEYCODE_ENTER){if(e.getAction()==KeyEvent.ACTION_UP)openKeyboard(search);return true;}return false;});
   search.setOnFocusChangeListener((v,f)->search.setBackground(bg(RAISED,14,f?2:1,f?ACCENT:STROKE)));}
  LinearLayout.LayoutParams sp=new LinearLayout.LayoutParams(-1,dp(52));sp.setMargins(side(),0,side(),dp(14));body.addView(search,sp);
  HorizontalScrollView chipsScroll=new HorizontalScrollView(this);chipsScroll.setHorizontalScrollBarEnabled(false);chipsScroll.setClipToPadding(false);
  LinearLayout chips=row();chips.setPadding(side(),dp(4),side(),dp(4));chipsScroll.addView(chips);body.addView(chipsScroll);
  LinearLayout extra=column();body.addView(extra);
  TextView title=bold(Lang.t("Популярное сейчас"),19,TEXT);title.setPadding(side(),dp(16),side(),dp(10));body.addView(title);
  Grid grid=new Grid(body);TextView status=text("",14,MUTED);status.setPadding(side(),dp(8),side(),0);body.addView(status);
  String[] query={""};int[] offset={0};boolean[] busy={false},end={false};int[] request={0};
  Runnable[] load=new Runnable[1];
  load[0]=()->{
   if(offset[0]==0)searchExtras(extra,query[0],request[0]+1,request);
   if(offset[0]==0&&Shikimori.link(query[0])!=null){++request[0];grid.clear();status.setText("");return;}
   SearchFilters f=filters;boolean local=!query[0].isEmpty()&&f.active();
   Map<String,String> p=local?Api.params("query",query[0],"fields",CARD_FIELDS+",type,isAiring"):!query[0].isEmpty()?Api.params("query",query[0]):f.active()?f.params():Api.params("isAiring","1");
   boolean reset=offset[0]==0;if(busy[0]&&!reset||end[0]&&!reset)return;busy[0]=true;int start=offset[0],req=++request[0],gen=generation;
   if(reset){grid.clear();status.setText(Lang.t("Загрузка…"));}
   io.execute(()->{try{JSONArray a=fetch(p,start,local?100:24);runOnUiThread(()->{if(gen!=generation||req!=request[0])return;for(int i=0;i<a.length();i++)if(!local||f.matches(a.optJSONObject(i)))grid.add(a.optJSONObject(i));offset[0]=start+24;end[0]=local||a.length()<24;busy[0]=false;status.setText(grid.count>0?"":f.active()?Lang.t("Ничего не нашлось. Попробуйте убрать часть фильтров."):Lang.t("Ничего не нашлось. Попробуйте другое название."));});}
    catch(Exception e){runOnUiThread(()->{if(req!=request[0])return;busy[0]=false;status.setText(e.getMessage());});}});
  };
  Runnable reset=()->{offset[0]=0;end[0]=false;busy[0]=false;title.setText(!query[0].isEmpty()?Lang.t("Аниме"):filters.active()?filters.title():Lang.t("Популярное сейчас"));title.setVisibility(Shikimori.link(query[0])!=null?View.GONE:View.VISIBLE);load[0].run();};
  Runnable[] drawChips=new Runnable[1];
  // Кнопка «Фильтры» и выбранное рядом с ней; нажатие на выбранное снимает его.
  drawChips[0]=()->{
   boolean focused=chips.hasFocus();chips.removeAllViews();List<SearchFilters.Tag> tags=filters.tags();
   List<TextView> all=new ArrayList<>();all.add(chip(Lang.t("≡  Фильтры{}",(tags.isEmpty()?"":"  "+tags.size())),false,()->SearchFilters.open(this,filters,n->{filters=n;drawChips[0].run();reset.run();})));
   for(SearchFilters.Tag t:tags){TextView c=chip(t.title+"  ✕",true,()->{t.remove.run();drawChips[0].run();reset.run();});c.setContentDescription(Lang.t("Убрать фильтр «{}»",t.title));all.add(c);}
   for(TextView c:all){LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-2,dp(38));lp.rightMargin=dp(8);chips.addView(c,lp);}
   if(focused&&tv)all.get(0).requestFocus();
  };
  drawChips[0].run();
  search.setOnEditorActionListener((v,id,e)->{if(id==EditorInfo.IME_ACTION_SEARCH||(e!=null&&e.getKeyCode()==KeyEvent.KEYCODE_ENTER)){query[0]=search.getText().toString().trim();((InputMethodManager)getSystemService(INPUT_METHOD_SERVICE)).hideSoftInputFromWindow(search.getWindowToken(),0);reset.run();return true;}return false;});
  if(!tv)search.addTextChangedListener(new android.text.TextWatcher(){Runnable pending;public void beforeTextChanged(CharSequence s,int a,int b,int c){}public void onTextChanged(CharSequence s,int a,int b,int c){}
   public void afterTextChanged(android.text.Editable s){if(pending!=null)handler.removeCallbacks(pending);pending=()->{String q=s.toString().trim();if(!q.equals(query[0])){query[0]=q;reset.run();}};handler.postDelayed(pending,400);}});
  scroll.setOnScrollChangeListener((v,x,y,ox,oy)->{if(y+v.getHeight()>body.getHeight()-dp(600)&&offset[0]>0)load[0].run();});
  reset.run();
  if(tv)search.post(search::requestFocus);
 }
 // Общий поиск: под строкой — манга MangaLib и комиксы Com-X полками и поиск на Шикимори. Ссылка Шикимори сразу открывает тайтл.
 // req — номер запроса аниме: ответ устаревшего запроса (пользователь печатает дальше) не рисуется.
 void searchExtras(LinearLayout extra,String q,int req,int[] request){
  extra.removeAllViews();if(q.isEmpty())return;int gen=generation;
  int[] link=Shikimori.link(q);
  if(link!=null){
   TextView note=text(Lang.t("Открываю ссылку Шикимори…"),14,MUTED);note.setPadding(side(),dp(8),side(),dp(8));extra.addView(note);
   io.execute(()->{String fail=null;try{
     if(link[0]==1){JSONArray a=fetch(Api.params("myAnimeListId",""+link[1]),0,1);
      if(a.length()>0){JSONObject it=a.optJSONObject(0);runOnUiThread(()->{if(gen==generation&&request[0]==req){note.setText("");openDetail(it,false);}});return;}
      String[] n=Shikimori.info("animes",link[1]);fail=n==null?Lang.t("Шикимори не ответил"):Lang.t("На Anime 365 нет «{}»",(n[0].isEmpty()?n[1]:n[0]));}
     else{Object[] r=Shikimori.resolveManga(this,link[1]);
      if(r!=null&&r[0]!=null){JSONObject m=(JSONObject)r[0];runOnUiThread(()->{if(gen==generation&&request[0]==req){note.setText("");manga.open(m);}});return;}
      fail=r==null?Lang.t("Шикимори не ответил"):Lang.t("Не нашлось на MangaLib и Com-X: «{}»",r[1]);}
    }catch(Exception e){fail=e.getMessage();}
    String f=fail;runOnUiThread(()->{if(gen==generation&&request[0]==req)note.setText(f);});});
   return;
  }
  for(String src:new String[]{Manga.LIB,Manga.COMX}){
   LinearLayout box=column();box.setVisibility(View.GONE);extra.addView(box);
   TextView t=bold(Manga.LIB.equals(src)?Lang.t("Манга · MangaLib"):Lang.t("Комиксы · Com-X"),19,TEXT);t.setPadding(side(),dp(16),side(),dp(10));box.addView(t);
   HorizontalScrollView hs=new HorizontalScrollView(this);hs.setHorizontalScrollBarEnabled(false);hs.setClipToPadding(false);hs.setClipChildren(false);
   LinearLayout items=row();items.setClipChildren(false);items.setPadding(side(),0,side(),0);hs.addView(items);box.addView(hs);
   io.execute(()->{try{List<JSONObject> list=Manga.search(this,src,q,1).items;runOnUiThread(()->{if(gen!=generation||request[0]!=req||list.isEmpty())return;
     for(int i=0;i<Math.min(15,list.size());i++){JSONObject m=list.get(i);LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-2,-2);lp.rightMargin=dp(12);items.addView(manga.card(m,posterWidth(),null,()->manga.open(m)),lp);}
     box.setVisibility(View.VISIBLE);});}catch(Exception ignored){}});
  }
  if(!tv){TextView s=bold(Lang.t("Найти «{}» на Шикимори ↗",q),14,ACCENT);s.setPadding(side(),dp(10),side(),dp(4));s.setOnClickListener(v->{try{startActivity(new Intent(Intent.ACTION_VIEW,android.net.Uri.parse(Shikimori.search(q))));}catch(Exception e){toast(Lang.t("Не удалось открыть браузер"));}});extra.addView(s);}
 }
 void openKeyboard(EditText e){e.requestFocus();((InputMethodManager)getSystemService(INPUT_METHOD_SERVICE)).showSoftInput(e,InputMethodManager.SHOW_IMPLICIT);}

 // ───────────── Моё ─────────────
 interface Choice{void run(boolean manga);}
 // Переключатель «Аниме / Манга» вверху «Моё» и «Загрузок».
 void kinds(LinearLayout body,boolean selected,Choice pick){
  LinearLayout seg=row();seg.setPadding(side(),0,side(),dp(10));
  String[] names={Lang.t("Аниме"),Lang.t("Манга")};
  for(int i=0;i<2;i++){boolean m=i==1;TextView c=chip(names[i],selected==m,()->{if(selected!=m)pick.run(m);});LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-2,dp(40));lp.rightMargin=dp(8);seg.addView(c,lp);}
  body.addView(seg);
 }
 int librarySection=0;
 void libraryScreen(){
  LinearLayout body=page();body.addView(header(Lang.t("Моё"),false));gap(body,8);
  kinds(body,libraryManga,m->{libraryManga=m;refresh();});
  if(libraryManga){manga.library(body);return;}
  LinearLayout seg=row();seg.setPadding(side(),0,side(),dp(16));
  String[] names={Lang.t("Мой список"),Lang.t("История")};
  for(int i=0;i<2;i++){int n=i;TextView c=chip(names[i],librarySection==i,()->{librarySection=n;refresh();});LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-2,dp(40));lp.rightMargin=dp(8);seg.addView(c,lp);}
  body.addView(seg);
  JSONArray a=State.list(this,librarySection==0?"favorites":"history");
  if(a.length()==0){TextView t=text(librarySection==0?Lang.t("Список пуст. Нажмите «Мой список» на странице аниме — оно появится здесь и на других устройствах."):Lang.t("Вы ещё ничего не смотрели. Начатые серии появятся здесь и на полке «Продолжить просмотр»."),15,MUTED);t.setPadding(side(),dp(20),side(),0);body.addView(t);return;}
  Grid grid=new Grid(body);for(int i=0;i<a.length();i++)grid.add(a.optJSONObject(i));
 }
 boolean isFavorite(JSONObject item){JSONArray a=State.list(this,"favorites");for(int i=0;i<a.length();i++)if(a.optJSONObject(i).optInt("id")==item.optInt("id"))return true;return false;}
 void toggleFavorite(JSONObject item){saveItem("favorites",item,true);}
 void saveItem(String key,JSONObject item,boolean toggle){JSONArray old=State.list(this,key),out=new JSONArray();boolean found=false;for(int i=0;i<old.length();i++)if(old.optJSONObject(i).optInt("id")==item.optInt("id"))found=true;if(!toggle||!found)out.put(cardOnly(item));for(int i=0;i<old.length()&&out.length()<50;i++){JSONObject o=old.optJSONObject(i);if(o.optInt("id")!=item.optInt("id"))out.put(o);}State.saveList(this,key,out,State.now());}
 // В список и историю кладём карточку без серий и описаний — меньше места и быстрее синхронизация.
 static JSONObject cardOnly(JSONObject item){JSONObject o=new JSONObject();for(String k:CARD_FIELDS.split(","))if(item.has(k))try{o.put(k,item.get(k));}catch(JSONException ignored){}return o;}

 // ───────────── Расписание ─────────────
 void scheduleScreen(){
  LinearLayout body=page();body.addView(header(Lang.t("Расписание"),true));
  TextView status=text(Lang.t("Загрузка…"),14,MUTED);status.setPadding(side(),dp(10),side(),0);body.addView(status);
  int gen=generation;
  io.execute(()->{try{
   JSONArray a=(JSONArray)Api.get(this,"series",Api.params("isAiring","1","isActive","1","limit","60","fields",CARD_FIELDS+",episodes"),false);
   java.text.SimpleDateFormat parse=new java.text.SimpleDateFormat("yyyy-MM-dd HH:mm:ss",Locale.US);parse.setTimeZone(TimeZone.getTimeZone("Europe/Moscow"));
   Map<Integer,ArrayList<Object[]>> days=new TreeMap<>();long now=System.currentTimeMillis();
   for(int i=0;i<a.length();i++){JSONObject o=a.optJSONObject(i);if(o==null||o.optInt("isHentai")!=0)continue;JSONArray eps=o.optJSONArray("episodes");JSONObject last=null;Date lastDate=null;
    if(eps!=null)for(int j=0;j<eps.length();j++){JSONObject e=eps.optJSONObject(j);try{Date d=parse.parse(e.optString("firstUploadedDateTime"));if(d!=null&&(lastDate==null||d.after(lastDate))){lastDate=d;last=e;}}catch(Exception ignored){}}
    if(last==null||now-lastDate.getTime()>21L*86400000)continue;Calendar c=Calendar.getInstance();c.setTime(lastDate);days.computeIfAbsent(c.get(Calendar.DAY_OF_WEEK),k->new ArrayList<>()).add(new Object[]{o,last,lastDate});}
   runOnUiThread(()->{if(gen!=generation)return;body.removeView(status);
    int today=Calendar.getInstance().get(Calendar.DAY_OF_WEEK);java.text.SimpleDateFormat show=new java.text.SimpleDateFormat("d MMMM, HH:mm",Lang.locale());
    String[] names={"",Lang.t("Воскресенье"),Lang.t("Понедельник"),Lang.t("Вторник"),Lang.t("Среда"),Lang.t("Четверг"),Lang.t("Пятница"),Lang.t("Суббота")};
    for(int k=0;k<7;k++){int day=(today-1+k)%7+1;ArrayList<Object[]> list=days.get(day);if(list==null)continue;list.sort((x,y)->((Date)y[2]).compareTo((Date)x[2]));
     TextView h=bold(k==0?Lang.t("Сегодня · {}",(Lang.english?names[day]:names[day].toLowerCase(Lang.locale()))):names[day],16,TEXT);h.setPadding(side(),dp(18),side(),dp(8));body.addView(h);
     for(Object[] x:list){JSONObject item=(JSONObject)x[0],ep=(JSONObject)x[1];body.addView(listRow(item,Lang.episode(ep)+" · "+show.format((Date)x[2]),()->openDetail(item,false)));}}
    TextView note=text(Lang.t("Дни посчитаны по выходу последних серий на Anime 365 — перевод может появиться чуть позже."),12,MUTED);note.setPadding(side(),dp(16),side(),0);body.addView(note);});
  }catch(Exception e){runOnUiThread(()->status.setText(e.getMessage()));}});
 }
 View listRow(JSONObject item,String caption,Runnable click){
  LinearLayout r=row();r.setId(View.generateViewId());r.setPadding(dp(10),dp(8),dp(10),dp(8));r.setFocusable(true);r.setDefaultFocusHighlightEnabled(false);r.setClickable(true);r.setBackground(bg(ROW,14));
  ImageView img=new ImageView(this);img.setScaleType(ImageView.ScaleType.CENTER_CROP);img.setBackground(bg(SURFACE,8));img.setClipToOutline(true);poster(img,item.optString("posterUrlSmall"),dp(70));
  r.addView(img,new LinearLayout.LayoutParams(dp(46),dp(69)));
  LinearLayout col=column();col.setPadding(dp(12),0,dp(8),0);
  TextView t=bold(Api.title(item),15,TEXT);t.setMaxLines(2);t.setEllipsize(android.text.TextUtils.TruncateAt.END);col.addView(t);
  col.addView(text(caption,13,State.hasNew(this,item.optInt("id"))?FRESH:MUTED));
  r.addView(col,new LinearLayout.LayoutParams(0,-2,1));
  TextView s=bold(scoreText(item),13,scoreColor(listScore(item)));r.addView(s);
  if(item.optInt("myAnimeListId")>0&&listScore(item)<=0){Shikimori.want(this,item.optInt("myAnimeListId"));live(s,()->{s.setText(scoreText(item));s.setTextColor(scoreColor(listScore(item)));});}
  r.setOnFocusChangeListener((v,f)->{r.setBackground(f?bg(0xff222a38,14,2,0xffffffff):bg(ROW,14));if(f&&tv)scrollIntoView(v);});
  r.setOnClickListener(v->click.run());
  LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-1,-2);lp.setMargins(side(),0,side(),dp(8));r.setLayoutParams(lp);
  return r;
 }

 // ───────────── Страница аниме ─────────────
 // «Продолжить» срабатывает один раз — при открытии, а не при каждом возврате из плеера.
 boolean autoResume;
 void openDetail(JSONObject item,boolean resume){autoResume=resume;push(()->detailScreen(item));}
 void toast(String s){Toast.makeText(this,s,Toast.LENGTH_SHORT).show();}
 TextView scoreBox(String label,double v){
  android.text.SpannableStringBuilder b=new android.text.SpannableStringBuilder(String.format(Lang.locale(),"%.1f",v));
  b.setSpan(new android.text.style.ForegroundColorSpan(scoreColor(v)),0,b.length(),33);b.setSpan(new android.text.style.RelativeSizeSpan(1.7f),0,b.length(),33);b.setSpan(new android.text.style.StyleSpan(Typeface.BOLD),0,b.length(),33);
  b.append("\n").append(label);
  TextView t=text("",10,MUTED);t.setText(b);t.setLineSpacing(0,.95f);t.setPadding(dp(10),dp(5),dp(10),dp(6));t.setBackground(bg(RAISED,10));
  LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-2,-2);lp.rightMargin=dp(8);t.setLayoutParams(lp);return t;
 }
 // Ссылка на Шикимори и, после входа, статус и оценка в списке пользователя.
 LinearLayout shikiRow(JSONObject item){
  LinearLayout r=row();r.setPadding(side(),dp(10),side(),0);
  if(!tv){Button open=pill(Lang.t("Открыть на Шикимори ↗"),false,()->{try{startActivity(new Intent(Intent.ACTION_VIEW,android.net.Uri.parse(Shikimori.url(item))));}catch(Exception e){toast(Lang.t("Не удалось открыть браузер"));}});r.addView(open,new LinearLayout.LayoutParams(-2,dp(40)));}
  if(Shikimori.signedIn(this)&&item.optInt("myAnimeListId")>0){
   if(!tv)r.addView(new View(this),new LinearLayout.LayoutParams(dp(8),1));
   Button mine=pill(rateTitle(item),false,null);mine.setOnClickListener(v->rateDialog(item,mine));r.addView(mine,new LinearLayout.LayoutParams(-2,dp(40)));
  }
  return r;
 }
 String rateTitle(JSONObject item){Shikimori.Rate x=Shikimori.rate(this,item);if(x==null)return Lang.t("＋  В список Шикимори");return Lang.t("Шикимори · {}{}",Shikimori.statusTitle(x.status),(x.score>0?" · ★ "+x.score:""));}
 int watchedCount(){int n=0;if(episodes!=null)for(JSONObject e:episodes)if(State.episodes(this).getBoolean("done-"+e.optInt("id"),false))n++;return n;}
 void rateDialog(JSONObject item,Button button){
  ArrayList<String> names=new ArrayList<>();for(String[] s:Shikimori.STATUSES)names.add(Lang.t(s[1]));names.add(Lang.t("Поставить оценку…"));
  boolean listed=Shikimori.rate(this,item)!=null;if(listed)names.add(Lang.t("Убрать из списка"));
  new AlertDialog.Builder(this).setTitle(Lang.t("Список Шикимори")).setItems(names.toArray(new String[0]),(d,n)->{
   if(n<Shikimori.STATUSES.length){String st=Shikimori.STATUSES[n][0];shikiWrite(button,item,()->Shikimori.setStatus(this,item,st));return;}
   if(listed&&n==Shikimori.STATUSES.length+1){shikiWrite(button,item,()->Shikimori.removeRate(this,item));return;}
   String[] marks=new String[11];marks[0]=Lang.t("Без оценки");for(int i=1;i<=10;i++)marks[i]="★ "+i;
   int watched=watchedCount();
   new AlertDialog.Builder(this).setTitle(Lang.t("Оценка")).setItems(marks,(d2,m)->shikiWrite(button,item,()->Shikimori.setScore(this,item,m,watched))).setNegativeButton(Lang.t("Отмена"),null).show();
  }).setNegativeButton(Lang.t("Закрыть"),null).show();
 }
 interface Job{void run()throws Exception;}
 void shikiWrite(Button button,JSONObject item,Job job){
  button.setEnabled(false);button.setText(Lang.t("Сохраняю…"));
  Shikimori.work.execute(()->{String err=null;try{job.run();}catch(Exception e){err=e.getMessage();}String m=err;
   runOnUiThread(()->{button.setEnabled(true);button.setText(Icons.of(rateTitle(item)));if(m!=null)toast(m);});});
 }
 void detailScreen(JSONObject item){
  boolean resume=autoResume;autoResume=false;int gen0=generation;
  State.withMal(this,item);LinearLayout body=page();current=item;episodes=null;detailMal=item.optInt("myAnimeListId");
  int top=tv?dp(250):dp(wide()?340:300);
  FrameLayout head=new FrameLayout(this);body.addView(head,new LinearLayout.LayoutParams(-1,top));
  head.addView(backdrop(item,top),new FrameLayout.LayoutParams(-1,top));head.addView(shade(),new FrameLayout.LayoutParams(-1,top));
  LinearLayout info=row();info.setGravity(Gravity.BOTTOM);info.setPadding(side(),dp(tv?16:56),side(),dp(6));
  ImageView cover=new ImageView(this);cover.setScaleType(ImageView.ScaleType.CENTER_CROP);cover.setBackground(bg(SURFACE,14));cover.setClipToOutline(true);cover.setElevation(dp(8));
  poster(cover,item.optString("posterUrl",item.optString("posterUrlSmall")),dp(240));
  info.addView(cover,new LinearLayout.LayoutParams(dp(tv?150:wide()?170:124),dp(tv?225:wide()?255:186)));
  LinearLayout texts=column();texts.setPadding(dp(16),0,0,0);
  TextView title=bold(Api.title(item),tv?28:wide()?30:22,TEXT);title.setMaxLines(4);title.setEllipsize(android.text.TextUtils.TruncateAt.END);texts.addView(title);
  TextView original=text("",14,MUTED);original.setMaxLines(2);original.setEllipsize(android.text.TextUtils.TruncateAt.END);original.setTextIsSelectable(!tv);gap(texts,2);texts.addView(original);show(original,Api.original(item));gap(texts,6);
  TextView metaLine=text("",13,MUTED);metaLine.setText(join(Lang.server(item.optString("typeTitle")),item.optInt("year")>0?""+item.optInt("year"):""));texts.addView(metaLine);
  TextView season=text(Lang.server(item.optString("season")),13,MUTED);texts.addView(season);
  gap(texts,8);LinearLayout scoreRow=row();scoreRow.setGravity(Gravity.CENTER_VERTICAL);texts.addView(scoreRow);
  JSONObject[] full={item};
  // Шикимори (она же MyAnimeList) и IMDb с seriesgraph.com; IMDb приходит позже.
  Runnable paintScores=()->{scoreRow.removeAllViews();int mal=full[0].optInt("myAnimeListId");double s=Shikimori.score(mal),im=Imdb.get(this,mal);
   if(s>0)scoreRow.addView(scoreBox("Shikimori",s));if(im>0)scoreRow.addView(scoreBox("IMDb",im));
   if(Shikimori.hasUhd(item.optInt("id"))){TextView u=bold("4K",12,ON_ACCENT);u.setPadding(dp(8),dp(3),dp(8),dp(3));u.setBackground(bg(ACCENT,6));scoreRow.addView(u);}};
  paintScores.run();live(scoreRow,paintScores);
  {int mal=item.optInt("myAnimeListId"),genImdb=generation;if(mal>0)io.execute(()->{double before=Imdb.get(this,mal),v=Imdb.load(this,mal);if(v!=before)runOnUiThread(()->{if(genImdb==generation)paintScores.run();});});}Shikimori.wantUhd(this,item.optInt("id"));if(item.optInt("myAnimeListId")>0)Shikimori.want(this,item.optInt("myAnimeListId"));
  info.addView(texts,new LinearLayout.LayoutParams(0,-2,1));
  if(!tv){Button back=iconButton("‹",Lang.t("Назад"),this::back);FrameLayout.LayoutParams bp=new FrameLayout.LayoutParams(dp(46),dp(46));bp.setMargins(side(),dp(4),0,0);head.addView(info,new FrameLayout.LayoutParams(-1,top));head.addView(back,bp);}
  else head.addView(info,new FrameLayout.LayoutParams(-1,top));

  LinearLayout actions=column();actions.setPadding(side(),dp(12),side(),0);body.addView(actions);
  Button play=pill(Lang.t("Загрузка серий…"),true,()->{});play.setLayoutParams(new LinearLayout.LayoutParams(tv?-2:-1,dp(tv?50:48)));actions.addView(play);
  FrameLayout playProgress=new FrameLayout(this);actions.addView(playProgress,new LinearLayout.LayoutParams(-1,-2));
  trRow=row();trRow.setVisibility(View.GONE);
  if(!tv)gap(actions,10);
  // На ТВ «Мой список» стоит рядом со «Смотреть», на телефоне — отдельной строкой со «Скачать все».
  LinearLayout second=row();
  if(tv){actions.removeView(play);actions.removeView(playProgress);second.addView(play);second.addView(new View(this),new LinearLayout.LayoutParams(dp(12),1));}
  actions.addView(second);
  Button fav=pill(isFavorite(item)?Lang.t("✓  В списке"):Lang.t("＋  Мой список"),false,null);fav.setOnClickListener(v->{toggleFavorite(item);fav.setText(Icons.of(isFavorite(item)?Lang.t("✓  В списке"):Lang.t("＋  Мой список")));});
  second.addView(fav,new LinearLayout.LayoutParams(tv?-2:0,dp(tv?50:46),tv?0:1));
  Button all=null;
  if(!tv){second.addView(new View(this),new LinearLayout.LayoutParams(dp(10),1));all=pill(Lang.t("↓  Скачать все"),false,()->{});second.addView(all,new LinearLayout.LayoutParams(0,dp(46),1));}
  trRow.setPadding(side(),dp(10),side(),0);body.addView(trRow);
  TextView status=text("",13,MUTED);status.setPadding(side(),dp(10),side(),0);body.addView(status);
  TextView about=text(description(item),14,BODY);about.setLineSpacing(0,1.15f);about.setPadding(side(),dp(10),side(),0);about.setMaxLines(3);about.setEllipsize(android.text.TextUtils.TruncateAt.END);body.addView(about);
  TextView moreText=bold(Lang.t("Ещё"),14,MUTED);moreText.setPadding(side(),dp(4),side(),dp(4));moreText.setVisibility(View.GONE);body.addView(moreText);
  moreText.setOnClickListener(v->{boolean open=about.getMaxLines()==3;about.setMaxLines(open?Integer.MAX_VALUE:3);moreText.setText(open?Lang.t("Свернуть"):Lang.t("Ещё"));});
  // Описание с Шикимори аккуратнее: если оно есть, заменяет описание Anime 365.
  String[] shikiAbout={null};
  Runnable fitAbout=()->about.post(()->moreText.setVisibility(about.getLayout()!=null&&about.getLayout().getEllipsisCount(Math.max(0,about.getLineCount()-1))>0?View.VISIBLE:View.GONE));
  if(item.optInt("myAnimeListId")>0)io.execute(()->{String t=Shikimori.text(this,item.optInt("myAnimeListId"));if(!t.isEmpty())runOnUiThread(()->{if(gen0==generation){shikiAbout[0]=t;about.setText(t);about.setVisibility(View.VISIBLE);fitAbout.run();}});});
  body.addView(shikiRow(item));
  HorizontalScrollView gs=new HorizontalScrollView(this);gs.setHorizontalScrollBarEnabled(false);LinearLayout genreRow=row();genreRow.setPadding(side(),dp(10),side(),dp(4));gs.addView(genreRow);body.addView(gs);
  LinearLayout seasonBox=column();body.addView(seasonBox);
  TextView epTitle=bold(Lang.t("Серии"),19,TEXT);epTitle.setPadding(side(),dp(18),side(),dp(8));body.addView(epTitle);
  LinearLayout list=column();body.addView(list);
  LinearLayout similar=column();body.addView(similar);
  Button allButton=all;
  int gen=generation;
  io.execute(()->{List<Seasons.Season> ss=Seasons.load(item.optInt("id"));if(!ss.isEmpty())runOnUiThread(()->{if(gen==generation)renderSeasons(seasonBox,ss);});});
  io.execute(()->{try{
   JSONObject d=(JSONObject)Api.get(this,"series/"+item.optInt("id"),Api.params(),false);
   State.healMal(this,item.optInt("id"),d.optInt("myAnimeListId"));
   JSONArray eps=d.optJSONArray("episodes");ArrayList<JSONObject> es=new ArrayList<>();
   if(eps!=null)for(int i=0;i<eps.length();i++){JSONObject e=eps.getJSONObject(i);if(e.optInt("isActive")==1)es.add(e);}
   // Трейлеры и спецвыпуски — в конце списка, как у Crunchyroll: сначала сами серии по порядку.
   Set<Integer> regular=new HashSet<>(State.regular(es));
   es.sort(Comparator.<JSONObject>comparingInt(e->regular.contains(e.optInt("id"))?0:1).thenComparingDouble(e->e.optDouble("episodeInt")));
   runOnUiThread(()->{if(gen!=generation)return;
    episodes=es;State.seen(this,item.optInt("id"),es.size());
    // Досмотренные до титров (≥ 90%), но не засчитанные серии — засчитываем.
    JSONObject almost=null;for(JSONObject e:es){int eid=e.optInt("id");if(!State.episodes(this).getBoolean("done-"+eid,false)&&State.nearlyDone(this,eid)){State.episodes(this).edit().putBoolean("done-"+eid,true).apply();almost=e;}}
    if(almost!=null)Shikimori.episodeFinished(this,item,almost);
    State.rememberEpisodes(this,item.optInt("id"),es);
    String text=shikiAbout[0]!=null?shikiAbout[0]:description(d);about.setText(text);about.setVisibility(text.isEmpty()?View.GONE:View.VISIBLE);
    fitAbout.run();
    full[0]=d;paintScores.run();if(item.optInt("myAnimeListId")<=0&&d.optInt("myAnimeListId")>0)Shikimori.want(this,d.optInt("myAnimeListId"));
    if(!Api.original(d).isEmpty())show(original,Api.original(d));
    metaLine.setText(join(Lang.server(d.optString("typeTitle")),d.optInt("year")>0?""+d.optInt("year"):""));season.setText(join(Lang.server(d.optString("season")),regular.isEmpty()?"":Lang.t("{} эп.",regular.size())));
    JSONArray g=d.optJSONArray("genres");
    if(g!=null)for(int i=0;i<g.length();i++){JSONObject o=g.optJSONObject(i);TextView c=chip(Lang.server(o.optString("title")),false,()->push(()->gridScreen(Lang.server(o.optString("title")),Api.params("genres",""+o.optInt("id")))));LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-2,dp(36));lp.rightMargin=dp(8);genreRow.addView(c,lp);}
    epTitle.setText(regular.isEmpty()?Lang.t("Серии"):Lang.t("Серии · {}",regular.size()));
    if(es.isEmpty())status.setText(Lang.t("На сайте пока нет серий этого аниме"));
    renderDetailActions(item,play,playProgress,allButton,status);
    if(d.optInt("myAnimeListId")>0)detailMal=d.optInt("myAnimeListId");
    renderEpisodes(item,list,status);
    if(detailMal>0){int mal=detailMal;Fillers.Marks before=Fillers.get(this,mal);io.execute(()->{Fillers.Marks m=Fillers.load(this,mal,Shikimori.maybeOngoing(mal));if(m!=null&&!m.same(before))runOnUiThread(()->{if(gen==generation&&detailMal==mal)paintFillers(m);});});}
    if(g!=null&&g.length()>0){StringBuilder ids=new StringBuilder();for(int i=0;i<Math.min(2,g.length());i++){if(ids.length()>0)ids.append(',');ids.append(g.optJSONObject(i).optInt("id"));}remoteShelf(similar,Lang.t("Похожие"),Api.params("genres",ids.toString()),item.optInt("id"));}
    if(tv)play.post(play::requestFocus);
    if(autoPlay!=0){int target=autoPlay;autoPlay=0;for(JSONObject e:es)if(e.optInt("id")==target){startEpisode(item,e,true,status);break;}}
    else if(autoNextAfter!=0){JSONObject n=nextEpisode(autoNextAfter);autoNextAfter=0;if(n!=null)startEpisode(item,n,true,status);}
    else if(resume){JSONObject e=resumeEpisode(item);if(e!=null)startEpisode(item,e,true,status);}
    if(!tv)startTicker(()->current==item&&updateDownloadButtons(list));
   });
  }catch(Exception e){runOnUiThread(()->{if(gen!=generation)return;status.setText(e.getMessage());play.setText(Lang.t("Повторить"));play.setOnClickListener(v->refresh());});}});
 }
 JSONObject resumeEpisode(JSONObject item){
  if(episodes==null||episodes.isEmpty())return null;int last=State.episodes(this).getInt("last-"+item.optInt("id"),0);
  // Трейлер не продолжаем — начинаем с первой серии.
  for(int i=0;i<episodes.size();i++)if(episodes.get(i).optInt("id")==last&&!"preview".equals(episodes.get(i).optString("episodeType")))return State.episodes(this).getBoolean("done-"+last,false)&&i+1<episodes.size()&&!"preview".equals(episodes.get(i+1).optString("episodeType"))?episodes.get(i+1):episodes.get(i);
  return episodes.get(0);
 }
 // Сезоны, как на сайте Anime 365: выбранный сезон открывается вместо текущего, «Назад» ведёт туда же, откуда пришли.
 void renderSeasons(LinearLayout box,List<Seasons.Season> ss){
  box.removeAllViews();
  TextView h=bold(Lang.t("Сезоны"),19,TEXT);h.setPadding(side(),dp(18),side(),dp(8));box.addView(h);
  HorizontalScrollView hs=new HorizontalScrollView(this);hs.setHorizontalScrollBarEnabled(false);hs.setClipToPadding(false);LinearLayout r=row();r.setPadding(side(),dp(2),side(),dp(2));hs.addView(r);box.addView(hs);
  for(Seasons.Season s:ss){TextView c=chip(s.label,s.current,()->{if(!s.current)switchSeason(s.item);});c.setContentDescription(s.title);LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-2,dp(tv?42:38));lp.rightMargin=dp(8);r.addView(c,lp);}
 }
 void switchSeason(JSONObject item){if(stack.isEmpty())return;autoResume=false;Entry e=new Entry(()->detailScreen(item));stack.set(stack.size()-1,e);generation++;stopTicker();e.show.run();}
 // Для кнопки «Серии» в плеере: серии этой страницы (id, название, просмотрена ли).
 String episodesExtra(int id){
  if(episodes==null||episodes.size()<2)return null;boolean has=false;JSONArray a=new JSONArray();
  try{for(JSONObject e:episodes){if(e.optInt("id")==id)has=true;a.put(new JSONObject().put("id",e.optInt("id")).put("title",Lang.episode(e)).put("done",State.episodes(this).getBoolean("done-"+e.optInt("id"),false)));}}catch(JSONException ignored){}
  return has?a.toString():null;
 }
 JSONObject nextEpisode(int id){if(episodes==null)return null;for(int i=0;i<episodes.size()-1;i++)if(episodes.get(i).optInt("id")==id)return episodes.get(i+1);return null;}
 void renderDetailActions(JSONObject item,Button play,FrameLayout progress,Button all,TextView status){
  JSONObject e=resumeEpisode(item);
  if(e==null){play.setText(Lang.t("Нет серий"));return;}
  int last=State.episodes(this).getInt("last-"+item.optInt("id"),0);if(last!=e.optInt("id")&&!State.episodes(this).getBoolean("done-"+last,false))last=0;boolean done=State.episodes(this).getBoolean("done-"+e.optInt("id"),false);
  play.setText(Icons.of("▶  "+(last==0?Lang.t("Смотреть · "):done?Lang.t("Пересмотреть · "):Lang.t("Продолжить · "))+Lang.episode(e)));
  play.setOnClickListener(v->startEpisode(item,e,false,status));
  // Запомненный перевод: серии включаются с ним без вопроса, «Сменить» открывает список.
  String remembered=State.episodes(this).getString("tr-"+item.optInt("id"),"");
  if(trRow!=null){trRow.removeAllViews();trRow.setVisibility(remembered.isEmpty()?View.GONE:View.VISIBLE);
   if(!remembered.isEmpty()){int bar=remembered.indexOf('|');String kind=bar<0?remembered:remembered.substring(0,bar),who=bar<0?"":remembered.substring(bar+1).replaceAll("^[\\s\\-–]+|[\\s\\-–]+$","");if(who.equals("Original"))who="";
    TextView t=text(Lang.t("Перевод: {}{}",kindName(kind),(who.isEmpty()?"":" · "+who)),13,MUTED);t.setMaxLines(2);t.setEllipsize(android.text.TextUtils.TruncateAt.END);trRow.setGravity(Gravity.CENTER_VERTICAL);trRow.addView(t,new LinearLayout.LayoutParams(0,-2,1));
    TextView change=chip(Lang.t("Сменить"),false,()->startEpisode(item,e,false,true,status));trRow.addView(change,new LinearLayout.LayoutParams(-2,dp(tv?40:36)));}}
  progress.removeAllViews();float f=State.fraction(this,e.optInt("id"));
  if(f>0&&f<1){FrameLayout.LayoutParams lp=new FrameLayout.LayoutParams(-1,dp(3));lp.setMargins(dp(30),dp(6),dp(30),0);progress.addView(progressLine(f),lp);}
  if(all!=null){Set<Integer> have=Downloads.ids(this);int n=0;for(JSONObject x:episodes)if(have.contains(x.optInt("id")))n++;all.setText(Icons.of(n>0?Lang.t("✓  Скачано {}",n):Lang.t("↓  Скачать все")));
   all.setOnClickListener(v->{Set<Integer> now=Downloads.ids(this);for(JSONObject x:episodes)if(!now.contains(x.optInt("id"))){translations(item,x,false,true,true,status);return;}status.setText(Lang.t("Все серии уже скачаны — они во вкладке «Загрузки»"));});}
 }
 LinearLayout trRow;
 final Map<Integer,TextView> downloadButtons=new HashMap<>();
 // Филлеры и рекапы с MyAnimeList: метки в строках серий обновляются на месте, без перерисовки списка (на ТВ не сбивается фокус).
 final Map<Integer,Object[]> fillerTags=new HashMap<>();
 int detailMal;
 void paintFillerTag(TextView t,String s){t.setText(s);t.setVisibility(s.isEmpty()?View.GONE:View.VISIBLE);boolean f=Lang.t("Филлер").equals(s);t.setTextColor(f?FRESH:RECAP);t.setBackground(bg(f?0x29ffb84d:0x2996aaff,6));}
 // Оценка серии с MyAnimeList: «★ 8,1», цвет как у остальных оценок.
 void paintRating(TextView t,double v){t.setText(v>0?String.format(Lang.locale(),"★ %.1f",v):"");t.setVisibility(v>0?View.VISIBLE:View.GONE);t.setTextColor(scoreColor(v));}
 void paintFillers(Fillers.Marks m){for(Object[] o:fillerTags.values()){paintFillerTag((TextView)o[0],Fillers.tag(m,(Double)o[1]));paintRating((TextView)o[2],Fillers.rating(m,(Double)o[1]));}}
 void renderEpisodes(JSONObject item,LinearLayout list,TextView status){
  list.removeAllViews();downloadButtons.clear();fillerTags.clear();
  Fillers.Marks marks=Fillers.get(this,detailMal);
  JSONObject resume=resumeEpisode(item);int last=State.episodes(this).getInt("last-"+item.optInt("id"),0);
  java.text.SimpleDateFormat parse=new java.text.SimpleDateFormat("yyyy-MM-dd HH:mm:ss",Locale.US),show=new java.text.SimpleDateFormat("d MMM yyyy",Lang.locale());
  View focus=null;
  Set<Integer> regular=new HashSet<>(State.regular(episodes));boolean extras=false;
  Set<Integer> onDevice=tv?Collections.emptySet():Downloads.doneIds(this);
  for(JSONObject e:episodes){
   // В «Серии · N» считаются только серии; трейлеры и спецвыпуски — отдельным блоком ниже.
   if(!extras&&!regular.isEmpty()&&!regular.contains(e.optInt("id"))){extras=true;TextView h=bold(Lang.t("Трейлеры и спецвыпуски"),17,TEXT);h.setPadding(side(),dp(14),side(),dp(8));list.addView(h);}
   int id=e.optInt("id");boolean done=State.episodes(this).getBoolean("done-"+id,false),cur=last!=0&&resume!=null&&resume.optInt("id")==id;float f=State.fraction(this,id);
   LinearLayout r=row();r.setPadding(dp(10),dp(8),dp(10),dp(8));
   LinearLayout main=row();main.setId(View.generateViewId());main.setFocusable(true);main.setDefaultFocusHighlightEnabled(false);main.setClickable(true);main.setContentDescription(Lang.episode(e));
   TextView icon=bold(done&&!cur?"✓":"▶",15,cur?ON_ACCENT:done?MUTED:TEXT);icon.setGravity(Gravity.CENTER);icon.setBackground(bg(cur?ACCENT:RAISED,10));main.addView(icon,new LinearLayout.LayoutParams(dp(44),dp(44)));
   LinearLayout col=column();col.setPadding(dp(12),0,dp(8),0);
   col.addView(bold(Lang.episode(e),15,done&&!cur?MUTED:TEXT));
   String date="";try{date=show.format(parse.parse(e.optString("firstUploadedDateTime")));}catch(Exception ignored){}
   ArrayList<String> parts=new ArrayList<>();if(cur)parts.add(Lang.t("Продолжить"));else if(done)parts.add(Lang.t("Просмотрено"));if(!date.isEmpty())parts.add(date);if(onDevice.contains(id))parts.add(Lang.t("на устройстве"));
   LinearLayout metaRow=row();metaRow.setGravity(Gravity.CENTER_VERTICAL);
   TextView tag=bold("",11,FRESH);tag.setPadding(dp(6),0,dp(6),0);LinearLayout.LayoutParams tlp=new LinearLayout.LayoutParams(-2,-2);tlp.rightMargin=dp(6);metaRow.addView(tag,tlp);
   TextView rating=bold("",12,MUTED);LinearLayout.LayoutParams rlp=new LinearLayout.LayoutParams(-2,-2);rlp.rightMargin=dp(8);metaRow.addView(rating,rlp);
   if(regular.contains(id))fillerTags.put(id,new Object[]{tag,e.optDouble("episodeInt"),rating});
   paintFillerTag(tag,Fillers.tag(regular.contains(id)?marks:null,e.optDouble("episodeInt")));
   paintRating(rating,Fillers.rating(regular.contains(id)?marks:null,e.optDouble("episodeInt")));
   metaRow.addView(text(String.join(" · ",parts),12,cur?PROGRESS:MUTED));
   col.addView(metaRow);
   if(f>0&&f<1){LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(dp(180),dp(3));lp.topMargin=dp(5);col.addView(progressLine(f),lp);}
   main.addView(col,new LinearLayout.LayoutParams(0,-2,1));
   main.setOnClickListener(v->startEpisode(item,e,false,status));
   main.setOnLongClickListener(v->{startEpisode(item,e,false,true,status);return true;});
   r.addView(main,new LinearLayout.LayoutParams(0,-2,1));
   if(!tv){TextView dl=bold("",20,TEXT);dl.setGravity(Gravity.CENTER);dl.setClickable(true);dl.setFocusable(true);r.addView(dl,new LinearLayout.LayoutParams(dp(44),dp(44)));downloadButtons.put(id,dl);
    dl.setOnClickListener(v->{JSONObject d=Downloads.item(this,id);if(d==null)translations(item,e,false,true,false,status);else{Downloads.Status s=Downloads.status(this,d);if(s.state==Downloads.FAILED)retryDownload(id);else confirmRemove(id,()->renderEpisodes(item,list,status));}});}
   Runnable paint=()->{r.setBackground(main.isFocused()&&tv?bg(0xff222a38,14,2,0xffffffff):bg(cur?SURFACE:ROW,14,1,cur?ACCENT&0x59ffffff:STROKE));};paint.run();
   main.setOnFocusChangeListener((v,fo)->{paint.run();if(fo&&tv)scrollIntoView(r);});
   LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-1,-2);lp.setMargins(side(),0,side(),dp(6));list.addView(r,lp);
   if(cur)focus=main;
  }
  updateDownloadButtons(list);
 }
 // true — какая-то из показанных серий ещё качается или ждёт в очереди.
 boolean updateDownloadButtons(LinearLayout list){
  if(downloadButtons.isEmpty())return false;JSONArray all=Downloads.items(this);long[] ids=new long[all.length()];Map<Integer,Long> dm=new HashMap<>();Map<Integer,JSONObject> rec=new HashMap<>();
  for(int i=0;i<all.length();i++){ids[i]=all.optJSONObject(i).optLong("dm");dm.put(all.optJSONObject(i).optInt("id"),ids[i]);rec.put(all.optJSONObject(i).optInt("id"),all.optJSONObject(i));}
  Map<Long,Downloads.Status> st=ids.length==0?new HashMap<>():Downloads.statuses(this,ids);boolean busy=false;
  for(Map.Entry<Integer,TextView> e:downloadButtons.entrySet()){
   Long id=dm.get(e.getKey());TextView b=e.getValue();
   if(id==null){changeText(b,"↓");b.setTextColor(TEXT);b.setContentDescription(Lang.t("Скачать"));continue;}
   Downloads.Status s=st.get(id);if(s==null)s=Downloads.fileStatus(this,rec.get(e.getKey()));
   if(s.state==Downloads.DONE){changeText(b,"✓");b.setTextColor(PROGRESS);b.setContentDescription(Lang.t("Скачано, нажмите чтобы удалить"));}
   else if(s.state==Downloads.FAILED){changeText(b,"↻");b.setTextColor(DANGER);b.setContentDescription(Lang.t("Ошибка загрузки, повторить"));}
   else{busy=true;b.setTextSize(12);changeText(b,s.total>0?(int)(s.progress()*100)+"%":"…");b.setTextColor(PROGRESS);b.setContentDescription(Lang.t("Загрузка"));continue;}
   b.setTextSize(20);
  }
  return busy;
 }
 void confirmRemove(int episode,Runnable after){new AlertDialog.Builder(this).setTitle(Lang.t("Удалить загрузку?")).setMessage(Lang.t("Серия пропадёт с устройства, смотреть её можно будет онлайн.")).setPositiveButton(Lang.t("Удалить"),(d,w)->{Downloads.remove(this,episode);after.run();}).setNegativeButton(Lang.t("Отмена"),null).show();}
 void retryDownload(int episode){io.execute(()->{try{Downloads.retry(this,episode);}catch(Exception e){runOnUiThread(()->alert(e.getMessage()));}runOnUiThread(()->{DownloadService.ensure(this);refresh();});});}
 // Android 13+: уведомления нужно разрешить, иначе прогресс загрузок в шторке не виден. Спрашиваем один раз, при первой загрузке.
 void askNotifications(){if(Build.VERSION.SDK_INT>=33&&checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS)!=android.content.pm.PackageManager.PERMISSION_GRANTED&&!Downloads.prefs(this).getBoolean("asked-notifications",false)){Downloads.prefs(this).edit().putBoolean("asked-notifications",true).apply();requestPermissions(new String[]{android.Manifest.permission.POST_NOTIFICATIONS},41);}}
 boolean hasDownload(int seriesId){JSONArray a=Downloads.items(this);for(int i=0;i<a.length();i++)if(a.optJSONObject(i).optInt("seriesId")==seriesId)return true;return false;}

 // Скачанная серия играет сразу из файла (как у Netflix), иначе — выбор перевода.
 // Выбранный раньше перевод включается сразу; choose — всё равно показать список («Сменить», долгое нажатие на серию).
 void startEpisode(JSONObject item,JSONObject ep,boolean auto,TextView status){startEpisode(item,ep,auto,false,status);}
 void startEpisode(JSONObject item,JSONObject ep,boolean auto,boolean choose,TextView status){
  JSONObject d=Downloads.item(this,ep.optInt("id"));
  if(!choose&&!tv&&d!=null&&Downloads.status(this,d).state==Downloads.DONE){playDownload(d,nextEpisode(ep.optInt("id"))!=null);return;}
  translations(item,ep,auto,false,false,choose,status);
 }
 static String signature(JSONObject t){return t.optString("type")+"|"+t.optString("authorsSummary");}
 static String kindName(String kind){switch(kind){case "subRu":return Lang.t("Русские субтитры");case "voiceRu":return Lang.t("Русская озвучка");case "raw":return Lang.t("Оригинал");case "subEn":return Lang.t("Английские субтитры");case "subJa":return Lang.t("Японские субтитры");case "subUk":return Lang.t("Украинские субтитры");case "voiceEn":return Lang.t("Английская озвучка");case "voiceJa":return Lang.t("Японская озвучка");case "voiceUk":return Lang.t("Украинская озвучка");default:return kind.startsWith("sub")?Lang.t("Субтитры на другом языке"):kind.startsWith("voice")?Lang.t("Озвучка на другом языке"):Lang.t("Оригинал");}}
 static boolean mainKind(String kind){return kind.equals("subRu")||kind.equals("voiceRu")||kind.equals("raw");}
 // Сайт иногда пишет в авторах «- Opus 2.0», «Original» или пустую строку — чистим.
 static String authors(JSONObject t){String a=t.optString("authorsSummary").replaceAll("^[\\s\\-–]+|[\\s\\-–]+$","");return a.equals("Original")?"":a;}
 static String trLabel(JSONObject t){String a=authors(t);String name=a.isEmpty()?(t.optString("type").equals("raw")?Lang.t("японская дорожка без перевода"):Lang.t("без названия")):a;return kindName(t.optString("type"))+" · "+name+(isBd(t)?" · BD":"")+(t.optInt("height")>=2160?" · 4K":"");}
 // BD — перевод сделан с Blu-ray диска (обычно чище картинка, без логотипов канала).
 static boolean isBd(JSONObject t){return "bd".equals(t.optString("qualityType"));}
 // Только настоящие варианты: без безымянных дублей, одна строка на команду и вид перевода (в лучшем качестве),
 // один «Оригинал»; выбранный раньше перевод — первым, дальше русские субтитры, озвучка, оригинал и другие языки.
 static ArrayList<JSONObject> cleanTranslations(JSONArray a,String remembered){
  LinkedHashMap<String,JSONObject> best=new LinkedHashMap<>();
  for(int i=0;i<a.length();i++){JSONObject t=a.optJSONObject(i);if(t==null)continue;String type=t.optString("type"),sig=signature(t);
   if(!type.equals("raw")&&authors(t).isEmpty()&&!sig.equals(remembered))continue;
   // ТВ- и BD-версии одной команды — разные варианты, обе остаются.
   String key=(type.equals("raw")&&!sig.equals(remembered)?"raw":sig)+(isBd(t)?"|bd":"");JSONObject old=best.get(key);
   if(old==null||t.optInt("height")>old.optInt("height")||t.optInt("height")==old.optInt("height")&&t.optInt("priority")>old.optInt("priority"))best.put(key,t);}
  ArrayList<JSONObject> out=new ArrayList<>(best.values());List<String> order=Arrays.asList("subRu","voiceRu","raw");
  out.sort(Comparator.<JSONObject>comparingInt(t->signature(t).equals(remembered)?-1:order.contains(t.optString("type"))?order.indexOf(t.optString("type")):3).thenComparingInt(t->isBd(t)?0:1).thenComparingInt(t->-t.optInt("priority")));
  return out;
 }
 void translations(JSONObject item,JSONObject ep,boolean auto,boolean download,boolean all,TextView status){translations(item,ep,auto,download,all,false,status);}
 void translations(JSONObject item,JSONObject ep,boolean auto,boolean download,boolean all,boolean choose,TextView status){
  status.setText(auto?Lang.t("{} — загрузка переводов…",Lang.episode(ep)):Lang.t("Загрузка переводов…"));
  String remembered=State.episodes(this).getString("tr-"+item.optInt("id"),"");int gen=generation;
  io.execute(()->{try{
   JSONArray a=(JSONArray)Api.get(this,"translations",Api.params("episodeId",""+ep.optInt("id"),"isActive","1","limit","100"),false);
   ArrayList<JSONObject> cleaned=cleanTranslations(a,remembered),ts=new ArrayList<>(),others=new ArrayList<>();
   for(JSONObject t:cleaned)(mainKind(t.optString("type"))||signature(t).equals(remembered)?ts:others).add(t);
   if(ts.isEmpty()){ts.addAll(others);others.clear();}
   runOnUiThread(()->{if(gen!=generation)return;status.setText("");
    if(ts.isEmpty()){alert(Lang.t("Нет доступных переводов"));return;}
    if(!choose&&!download&&!remembered.isEmpty()&&signature(ts.get(0)).equals(remembered)){play(item,ep,ts.get(0),status);return;}
    String title=download?(all?Lang.t("Скачать все серии"):Lang.t("Скачать · {}",Lang.episode(ep))):Lang.t("{} — перевод",Lang.episode(ep));
    chooseTranslation(title,ts,others,remembered,t->{if(download)download(item,ep,t,all,status);else play(item,ep,t,status);});
   });
  }catch(Exception e){runOnUiThread(()->{if(gen==generation)status.setText(e.getMessage());alert(e.getMessage());});}});
 }
 interface Pick{void run(JSONObject t);}
 // Список переводов: основные сразу, другие языки — по пункту «Другие языки».
 void chooseTranslation(String title,ArrayList<JSONObject> main,ArrayList<JSONObject> others,String remembered,Pick pick){
  ArrayList<String> names=new ArrayList<>();for(JSONObject t:main)names.add((signature(t).equals(remembered)?"★ ":"")+trLabel(t));
  if(!others.isEmpty())names.add(Lang.t("Другие языки · {}",others.size()));
  new AlertDialog.Builder(this).setTitle(title).setItems(names.toArray(new String[0]),(d,n)->{
   if(n<main.size()){pick.run(main.get(n));return;}
   ArrayList<JSONObject> all=new ArrayList<>(main);all.addAll(others);chooseTranslation(title,all,new ArrayList<>(),remembered,pick);
  }).setNegativeButton(Lang.t("Закрыть"),null).show();
 }
 void download(JSONObject item,JSONObject ep,JSONObject tr,boolean all,TextView status){
  if(Api.token(this).isEmpty()&&Downloads.testUrl==null){login();return;}
  status.setText(Lang.t("Ставлю в очередь: {}…",Lang.episode(ep)));askNotifications();
  JSONObject card=cardOnly(item);ArrayList<JSONObject> rest=new ArrayList<>();
  if(all&&episodes!=null)for(JSONObject e:episodes)if(e!=ep&&Downloads.item(this,e.optInt("id"))==null)rest.add(e);
  io.execute(()->{try{
   Downloads.enqueue(this,card,ep,tr);DownloadService.ensure(this);
   // Скачивание не делает аниме «начатым» — запоминаем только перевод для следующих серий.
   State.episodes(this).edit().putString("tr-"+item.optInt("id"),signature(tr)).apply();
   // Остальные серии — тем же переводом: у каждой серии свои id переводов, совпадают команда и тип.
   for(int i=0;i<rest.size();i++){JSONObject e=rest.get(i);int n=i+1;runOnUiThread(()->status.setText(Lang.t("Ставлю в очередь: {} из {}…",n,rest.size())));
    try{JSONArray ts=(JSONArray)Api.get(this,"translations",Api.params("episodeId",""+e.optInt("id"),"isActive","1","limit","100"),false);JSONObject match=null;
     for(int j=0;j<ts.length();j++)if(signature(ts.getJSONObject(j)).equals(signature(tr))){match=ts.getJSONObject(j);break;}
     if(match==null)for(int j=0;j<ts.length();j++)if(ts.getJSONObject(j).optString("type").equals(tr.optString("type"))){match=ts.getJSONObject(j);break;}
     if(match!=null)Downloads.enqueue(this,card,e,match);}catch(Exception ignored){}}
   runOnUiThread(()->{status.setText(Lang.t("Загрузка идёт — прогресс в уведомлениях и во вкладке «Загрузки»"));DownloadService.ensure(this);refresh();});
  }catch(Exception e){runOnUiThread(()->{status.setText(e.getMessage());alert(e.getMessage());});}});
 }
 // Запоминает начатую серию: по этим ключам работают «Продолжить», синхронизация и плитка на Night TV.
 void rememberPlay(JSONObject item,JSONObject ep,JSONObject tr){
  JSONObject card=cardOnly(item);
  State.lastPlay(this).edit().putString("item",card.toString()).putString("episode",ep.toString()).putString("translation",tr.toString()).putLong("t",State.now()).apply();
  State.episodes(this).edit().putInt("last-"+item.optInt("id"),ep.optInt("id")).putString("tr-"+item.optInt("id"),signature(tr)).putLong("stamp-"+item.optInt("id"),State.now()).putString("eptitle-"+item.optInt("id"),ep.optInt("id")+"|"+ep.optString("episodeFull")).apply();
  saveItem("history",card,false);saveContinuePoster(card);
 }
 void play(JSONObject item,JSONObject ep,JSONObject tr,TextView status){
  if(Api.token(this).isEmpty()){login();return;}
  rememberPlay(item,ep,tr);
  boolean hasNext=nextEpisode(ep.optInt("id"))!=null;
  status.setText(Lang.t("Подготовка видео и субтитров…"));
  io.execute(()->{try{
   JSONObject d=(JSONObject)Api.get(this,"translations/embed/"+tr.optInt("id"),Api.params(),true);
   TreeMap<Integer,ArrayList<String>> grouped=new TreeMap<>(Collections.reverseOrder());
   // Сначала ссылки на видеосервер (самый быстрый сервер первым), ссылки «download» сайта отвечают 403 и идут последними.
   JSONArray list=d.optJSONArray("stream");ArrayList<String> seen=new ArrayList<>();
   if(list!=null)for(int i=0;i<list.length();i++){JSONObject o=list.getJSONObject(i);JSONArray u=o.optJSONArray("urls");if(u!=null)for(int n=0;n<u.length();n++){String url=Api.absolute(u.getString(n));seen.add(url);ArrayList<String> g=grouped.computeIfAbsent(o.optInt("height"),h->new ArrayList<>());for(String v:Servers.preferred(this,url))if(!g.contains(v))g.add(v);}}
   Servers.remember(this,seen);
   list=d.optJSONArray("download");
   if(list!=null)for(int i=0;i<list.length();i++){JSONObject o=list.getJSONObject(i);grouped.computeIfAbsent(o.optInt("height"),h->new ArrayList<>()).add(Api.absolute(o.getString("url")));}
   TreeMap<Integer,String> options=new TreeMap<>(Collections.reverseOrder());JSONArray alternatives=new JSONArray();
   for(Map.Entry<Integer,ArrayList<String>> entry:grouped.entrySet()){if(!entry.getValue().isEmpty()){options.put(entry.getKey(),entry.getValue().get(0));alternatives.put(new JSONArray(entry.getValue()));}}
   if(options.isEmpty())throw new Exception(Lang.t("Нет ссылки на видео. Проверьте подписку или выберите другой перевод."));
   String subs=d.optString("subtitlesUrl","");
   if(tr.optString("type").startsWith("sub")&&subs.isEmpty())throw new Exception(Lang.t("Сайт не вернул субтитры. Выберите другой перевод."));
   ArrayList<String> urls=new ArrayList<>(options.values()),labels=new ArrayList<>();for(Integer h:options.keySet())labels.add(h>0?h+"p":Lang.t("Авто"));
   Intent in=new Intent(this,PlayerActivity.class);
   in.putStringArrayListExtra("urls",urls);in.putExtra("alternatives",alternatives.toString());in.putStringArrayListExtra("labels",labels);
   in.putExtra("subtitles",subs.isEmpty()?"":Api.absolute(subs));in.putExtra("title",Api.title(item)+" · "+Lang.episode(ep));
   in.putExtra("key","position-"+tr.optInt("id"));in.putExtra("episode",ep.optInt("id"));in.putExtra("hasNext",hasNext);String eps=episodesExtra(ep.optInt("id"));if(eps!=null)in.putExtra("episodes",eps);
   runOnUiThread(()->{status.setText("");startActivityForResult(in,7);});
  }catch(Exception e){runOnUiThread(()->{status.setText(e.getMessage());alert(e.getMessage());});}});
 }
 void playDownload(JSONObject d,boolean hasNext){
  rememberPlay(d.optJSONObject("series"),d.optJSONObject("episode"),d.optJSONObject("translation"));
  startActivityForResult(Downloads.playIntent(this,d,hasNext),7);
 }

 // ───────────── Загрузки ─────────────
 void downloadsScreen(){
  LinearLayout body=page();body.addView(header(Lang.t("Загрузки"),false));gap(body,6);
  kinds(body,downloadsManga,m->{downloadsManga=m;refresh();});
  if(downloadsManga){manga.downloads(body);return;}
  JSONArray a=Downloads.items(this);
  LinkedHashMap<Integer,ArrayList<JSONObject>> groups=new LinkedHashMap<>();
  ArrayList<JSONObject> all=new ArrayList<>();for(int i=0;i<a.length();i++)all.add(a.optJSONObject(i));
  all.sort((x,y)->Long.compare(y.optLong("created"),x.optLong("created")));
  for(JSONObject o:all)groups.computeIfAbsent(o.optInt("seriesId"),k->new ArrayList<>()).add(o);
  Map<Integer,TextView> captions=new HashMap<>();
  // Филлер, рекап и оценка серии с MyAnimeList; malId → {метка, оценка, номер серии}. Трейлеры и спецвыпуски — без них.
  Map<Integer,ArrayList<Object[]>> marksViews=new HashMap<>();
  if(groups.isEmpty()){
   LinearLayout box=column();box.setGravity(Gravity.CENTER_HORIZONTAL);box.setPadding(side(),dp(40),side(),dp(20));
   TextView icon=bold("↓",40,MUTED);box.addView(icon);gap(box,8);
   TextView t=bold(Lang.t("Здесь будут ваши загрузки"),18,TEXT);t.setGravity(Gravity.CENTER);box.addView(t);gap(box,6);
   TextView s=text(Lang.t("Нажмите ↓ рядом с серией, чтобы смотреть её без интернета — в дороге, в самолёте, где угодно"),14,MUTED);s.setGravity(Gravity.CENTER);box.addView(s);gap(box,16);
   box.addView(pill(Lang.t("Найти, что скачать"),true,()->showTab(0)));body.addView(box);
  }
  for(ArrayList<JSONObject> list:groups.values()){
   list.sort(Comparator.comparingDouble(o->o.optJSONObject("episode").optDouble("episodeInt")));
   JSONObject series=list.get(0).optJSONObject("series");long total=0;for(JSONObject o:list){java.io.File f=new java.io.File(Downloads.folder(this),o.optInt("id")+".mp4");total+=f.length();}
   body.addView(listRow(series,list.size()+" "+plural(list.size())+" · "+Downloads.size(total),()->openDetail(series,false)));
   for(JSONObject o:list){
    LinearLayout r=row();r.setPadding(dp(14),dp(10),dp(10),dp(10));r.setBackground(bg(ROW,14,1,STROKE));r.setClickable(true);
    TextView icon=bold("▶",15,TEXT);icon.setGravity(Gravity.CENTER);icon.setBackground(bg(RAISED,999));r.addView(icon,new LinearLayout.LayoutParams(dp(40),dp(40)));
    LinearLayout col=column();col.setPadding(dp(12),0,0,0);
    col.addView(bold(Lang.episode(o.optJSONObject("episode")),15,TEXT));
    {JSONObject ep=o.optJSONObject("episode");String type=ep.optString("episodeType");int mal=series.optInt("myAnimeListId");
     if(mal>0&&!"preview".equals(type)&&!"special".equals(type)){
      LinearLayout mr=row();mr.setGravity(Gravity.CENTER_VERTICAL);
      TextView tag=bold("",11,FRESH);tag.setPadding(dp(6),0,dp(6),0);LinearLayout.LayoutParams tlp=new LinearLayout.LayoutParams(-2,-2);tlp.rightMargin=dp(6);mr.addView(tag,tlp);
      TextView rating=bold("",12,MUTED);mr.addView(rating);
      Fillers.Marks m=Fillers.get(this,mal);double n=ep.optDouble("episodeInt");
      paintFillerTag(tag,Fillers.tag(m,n));paintRating(rating,Fillers.rating(m,n));
      mr.setVisibility(Fillers.tag(m,n).isEmpty()&&Fillers.rating(m,n)<=0?View.GONE:View.VISIBLE);
      col.addView(mr);marksViews.computeIfAbsent(mal,k->new ArrayList<>()).add(new Object[]{tag,rating,n,mr});}}
    TextView cap=text("",12,MUTED);cap.setSingleLine(true);cap.setEllipsize(android.text.TextUtils.TruncateAt.END);col.addView(cap);captions.put(o.optInt("id"),cap);cap.setTag(icon);
    r.addView(col,new LinearLayout.LayoutParams(0,-2,1));
    // Удаление видно сразу: красная кнопка вместо скрытого долгого нажатия.
    if(!tv){TextView del=bold(Lang.t("Удалить"),13,0xffffffff);del.setGravity(Gravity.CENTER);del.setPadding(dp(12),0,dp(12),0);del.setBackground(bg(0xffd93a3a,999));del.setClickable(true);del.setContentDescription(Lang.t("Удалить загрузку"));del.setOnClickListener(v->confirmRemove(o.optInt("id"),this::refresh));LinearLayout.LayoutParams dl=new LinearLayout.LayoutParams(-2,dp(32));dl.leftMargin=dp(8);r.addView(del,dl);}
    r.setOnClickListener(v->{Downloads.Status s=Downloads.status(this,o);if(s.state==Downloads.DONE){JSONObject next=null;for(JSONObject x:list)if(x.optJSONObject("episode").optDouble("episodeInt")>o.optJSONObject("episode").optDouble("episodeInt")&&Downloads.done(this,x.optInt("id"))){next=x;break;}playDownload(o,next!=null);}else if(s.state==Downloads.FAILED){retryDownload(o.optInt("id"));}});
    r.setOnLongClickListener(v->{confirmRemove(o.optInt("id"),this::refresh);return true;});
    LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-1,-2);lp.setMargins(side()+dp(20),0,side(),dp(6));body.addView(r,lp);
   }
   gap(body,10);
  }
  // Пометки, которых ещё нет или которые устарели, догружаем и перерисовываем на месте (фокус пульта не сбивается).
  {int gen=generation;for(Map.Entry<Integer,ArrayList<Object[]>> en:marksViews.entrySet()){int mal=en.getKey();ArrayList<Object[]> views=en.getValue();Fillers.Marks before=Fillers.get(this,mal);
   io.execute(()->{Fillers.Marks m=Fillers.load(this,mal,Shikimori.maybeOngoing(mal));if(m==null||m.same(before))return;
    runOnUiThread(()->{if(gen!=generation)return;for(Object[] v:views){double n=(Double)v[2];String t=Fillers.tag(m,n);double r=Fillers.rating(m,n);paintFillerTag((TextView)v[0],t);paintRating((TextView)v[1],r);((View)v[3]).setVisibility(t.isEmpty()&&r<=0?View.GONE:View.VISIBLE);}});});}}
  // Настройки загрузок: качество, только Wi‑Fi, удалять просмотренные.
  TextView h=bold(Lang.t("Настройки загрузок"),16,TEXT);h.setPadding(side(),dp(18),side(),dp(8));body.addView(h);
  SharedPreferences p=Downloads.prefs(this);
  body.addView(settingRow(Lang.t("Качество"),Downloads.quality(this)>=Downloads.BEST?Lang.t("Наилучшее"):Downloads.quality(this)+"p",()->{int q=Downloads.quality(this);p.edit().putInt("quality",q>=Downloads.BEST?1080:q==1080?720:q==720?480:Downloads.BEST).apply();refresh();}));
  body.addView(toggleRow(Lang.t("Только по Wi‑Fi"),Downloads.wifiOnly(this),v->p.edit().putBoolean("wifi",v).apply()));
  body.addView(toggleRow(Lang.t("Удалять просмотренные"),Downloads.autoDelete(this),v->p.edit().putBoolean("autodelete",v).apply()));
  TextView foot=text(Lang.t("Занято {} · свободно {}. Серии хранятся в папке приложения и удаляются вместе с ним.",Downloads.size(Downloads.used(this)),Downloads.size(Downloads.free(this))),12,MUTED);
  // Скорость каждой загрузки — по приросту байтов между обновлениями, сглаженная.
  Map<Integer,double[]> rates=new HashMap<>();
  foot.setPadding(side(),dp(8),side(),0);body.addView(foot);
  java.util.function.BooleanSupplier update=()->{boolean busy=false;
   JSONArray items=Downloads.items(this);long[] ids=new long[items.length()];for(int i=0;i<ids.length;i++)ids[i]=items.optJSONObject(i).optLong("dm");
   Map<Long,Downloads.Status> st=ids.length==0?new HashMap<>():Downloads.statuses(this,ids);
   for(int i=0;i<items.length();i++){JSONObject o=items.optJSONObject(i);TextView cap=captions.get(o.optInt("id"));if(cap==null)continue;
    Downloads.Status s=st.get(o.optLong("dm"));if(s==null)s=Downloads.fileStatus(this,o);TextView icon=(TextView)cap.getTag();
    String tr=trLabel(o.optJSONObject("translation"));
    if(s.state==Downloads.DONE){changeText(cap,Downloads.label(o.optInt("height"))+" · "+Downloads.size(s.total)+" · "+tr);cap.setTextColor(MUTED);changeText(icon,"▶");icon.setTextSize(15);icon.setTextColor(TEXT);}
    else if(s.state==Downloads.FAILED){changeText(cap,Lang.t("{} · нажмите, чтобы повторить",(s.error==null?Lang.t("Ошибка"):s.error)));cap.setTextColor(DANGER);changeText(icon,"↻");icon.setTextSize(15);icon.setTextColor(DANGER);}
    else{busy=true;long now=SystemClock.elapsedRealtime();double[] r=rates.get(o.optInt("id"));if(r==null)rates.put(o.optInt("id"),r=new double[]{s.bytes,now,0});else if(now-r[1]>=800){double v=Math.max(0,(s.bytes-r[0])*1000.0/(now-r[1]));r[2]=r[2]==0?v:r[2]*.7+v*.3;r[0]=s.bytes;r[1]=now;}
     String speed=r[2]>1024?Lang.t(" · {}/с",Downloads.size((long)r[2])):"";
     changeText(cap,s.error!=null?s.error:s.total>0?Lang.t("{}% · {} из {}{}",(int)(s.progress()*100),Downloads.size(s.bytes),Downloads.size(s.total),speed):Lang.t("Подготовка…"));cap.setTextColor(PROGRESS);changeText(icon,s.total>0?(int)(s.progress()*100)+"":"…");icon.setTextSize(12);icon.setTextColor(PROGRESS);}
   }
   return busy;};
  update.getAsBoolean();startTicker(update);
 }
 static String plural(int n){return Lang.english?Lang.t(n==1?"серия":"серии"):n%10==1&&n%100!=11?Lang.t("серия"):n%10>=2&&n%10<=4&&(n%100<12||n%100>14)?Lang.t("серии"):Lang.t("серий");}
 View settingRow(String title,String value,Runnable click){
  LinearLayout r=row();r.setPadding(dp(16),dp(14),dp(16),dp(14));r.setBackground(bg(ROW,14));r.setClickable(true);r.setFocusable(true);r.setDefaultFocusHighlightEnabled(false);
  r.addView(text(title,16,TEXT),new LinearLayout.LayoutParams(0,-2,1));r.addView(bold(value+"  ⌄",15,MUTED));r.setOnClickListener(v->click.run());
  LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-1,-2);lp.setMargins(side(),0,side(),dp(6));r.setLayoutParams(lp);return r;
 }
 interface Toggle{void set(boolean v);}
 View toggleRow(String title,boolean on,Toggle t){
  LinearLayout r=row();r.setPadding(dp(16),dp(6),dp(10),dp(6));r.setBackground(bg(ROW,14));
  r.addView(text(title,16,TEXT),new LinearLayout.LayoutParams(0,-2,1));Switch s=new Switch(this);s.setChecked(on);s.setOnCheckedChangeListener((v,c)->t.set(c));r.addView(s);
  LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-1,-2);lp.setMargins(side(),0,side(),dp(6));r.setLayoutParams(lp);return r;
 }

 // ───────────── Аккаунт ─────────────
 void login(){
  if(!Api.token(this).isEmpty()){push(this::accountScreen);return;}
  LinearLayout form=column();form.setPadding(dp(24),dp(8),dp(24),dp(8));
  EditText mail=new EditText(this);mail.setHint("E-mail");mail.setSingleLine(true);mail.setInputType(33);form.addView(mail);
  EditText pass=new EditText(this);pass.setHint(Lang.t("Пароль"));pass.setSingleLine(true);pass.setInputType(129);form.addView(pass);
  TextView note=text(Lang.t("Пароль отправляется только Anime 365. Сохраняется зашифрованный токен, не пароль."),13,MUTED);form.addView(note);
  AlertDialog dialog=new AlertDialog.Builder(this).setTitle(Lang.t("Вход в Anime 365")).setView(form).setPositiveButton(Lang.t("Войти"),null).setNegativeButton(Lang.t("Отмена"),null).create();
  dialog.setOnShowListener(d->dialog.getButton(-1).setOnClickListener(v->{String email=mail.getText().toString().trim(),password=pass.getText().toString();if(email.isEmpty()||password.isEmpty())return;dialog.getButton(-1).setEnabled(false);
   io.execute(()->{try{JSONObject r=(JSONObject)Api.get(this,"login",Api.params("app","universal","email",email,"password",password),false);Api.saveToken(this,r.getString("access_token"));runOnUiThread(()->{pass.setText("");dialog.dismiss();renderTabs();refresh();});}
    catch(Exception e){runOnUiThread(()->{note.setText(e.getMessage());dialog.getButton(-1).setEnabled(true);});}});}));
  dialog.setOnDismissListener(d->pass.setText(""));dialog.show();
 }
 // Аккаунт: подписка и видеосерверы с проверкой скорости.
 void accountScreen(){
  LinearLayout body=page();body.addView(header(Lang.t("Аккаунт"),true));gap(body,8);
  LinearLayout card=panel(body);
  TextView name=bold("Anime 365",18,TEXT);card.addView(name);gap(card,6);
  TextView sub=text(Lang.t("Проверяю подписку…"),15,MUTED);card.addView(sub);TextView left=text("",13,MUTED);card.addView(left);
  int gen=generation;
  io.execute(()->{try{JSONObject me=(JSONObject)Api.get(this,"me",Api.params(),true);runOnUiThread(()->{if(gen!=generation)return;
    name.setText(me.optString("name","Anime 365"));
    if(me.optBoolean("isPremium")){Date until=null;try{java.text.SimpleDateFormat f=new java.text.SimpleDateFormat("yyyy-MM-dd HH:mm:ss",Locale.US);f.setTimeZone(TimeZone.getTimeZone("Europe/Moscow"));until=f.parse(me.optString("premiumUntil"));}catch(Exception ignored){}
     sub.setText(Icons.of(until==null?Lang.t("✓ Подписка активна"):Lang.t("✓ Подписка активна до {}",new java.text.SimpleDateFormat("d MMMM yyyy",Lang.locale()).format(until))));sub.setTextColor(SCORE_HIGH);sub.setTypeface(Typeface.DEFAULT_BOLD);
     if(until!=null){long days=(until.getTime()-System.currentTimeMillis())/86400000L;left.setText(days>0?Lang.t("Осталось {} дн.",days):Lang.t("Срок заканчивается сегодня"));left.setTextColor(days<14?FRESH:MUTED);}}
    else{sub.setText(Icons.of(Lang.t("✕ Подписки нет — видео в высоком качестве и загрузки могут быть недоступны")));sub.setTextColor(DANGER);}});}
   catch(Exception e){runOnUiThread(()->{if(gen==generation)sub.setText(e.getMessage());});}});

  LinearLayout servers=panel(body);
  servers.addView(bold(Lang.t("Сервер видео"),18,TEXT));gap(servers,6);
  servers.addView(text(Lang.t("Выбирается автоматически: видео и загрузки идут через самый быстрый сервер. Если он не ответит, плеер возьмёт ссылку сайта."),13,MUTED));gap(servers,10);
  LinearLayout more=column();more.setVisibility(View.GONE);
  Button toggle=pill(Lang.t("Подробнее"),false,null);servers.addView(toggle);
  toggle.setOnClickListener(v->{boolean show=more.getVisibility()!=View.VISIBLE;more.setVisibility(show?View.VISIBLE:View.GONE);toggle.setText(show?Lang.t("Скрыть"):Lang.t("Подробнее"));});
  gap(servers,8);servers.addView(more);
  LinearLayout table=column();more.addView(table);
  TextView note=text("",13,MUTED);
  Runnable drawSaved=()->{table.removeAllViews();Map<String,Double> m=Servers.speeds(this);for(String h:Servers.seen(this))table.addView(serverRow(table.getChildCount()+1,h,m.containsKey(h)?m.get(h):-1,m.containsKey(h)?null:Lang.t("не проверен")));
   long t=Servers.tested(this);note.setText(t==0?Lang.t("Серверы ещё не проверялись"):Lang.t("Последняя проверка: {}",android.text.format.DateUtils.getRelativeTimeSpanString(t)));};
  drawSaved.run();
  gap(more,8);
  Button test=pill(Lang.t("Проверить серверы"),true,null);more.addView(test);gap(more,6);more.addView(note);
  test.setOnClickListener(v->{test.setEnabled(false);test.setText(Lang.t("Проверяю…"));table.removeAllViews();note.setText("");
   io.execute(()->{try{String sample=Servers.sample(this);List<Servers.Result> res=Servers.test(this,sample,r->runOnUiThread(()->{if(gen==generation)table.addView(serverRow(table.getChildCount()+1,r.host,r.mbit,r.error));}));
     runOnUiThread(()->{if(gen!=generation)return;test.setEnabled(true);test.setText(Lang.t("Проверить серверы"));drawSaved.run();
      List<Servers.Result> bad=new ArrayList<>();for(Servers.Result r:res)if(r.mbit<0)bad.add(r);for(Servers.Result r:bad)table.addView(serverRow(table.getChildCount()+1,r.host,-1,r.error));});}
    catch(Exception e){runOnUiThread(()->{if(gen!=generation)return;test.setEnabled(true);test.setText(Lang.t("Проверить серверы"));note.setText(e.getMessage());note.setTextColor(DANGER);});}});});

  LinearLayout upd=panel(body);upd.addView(bold(Lang.t("Обновления"),18,TEXT));gap(upd,6);
  upd.addView(text(Lang.t("Установлена версия {}. Новые версии выходят на GitHub — приложение проверяет их само раз в несколько часов.",Updater.current(this)),14,MUTED));gap(upd,10);
  upd.addView(pill(Lang.t("Проверить обновления"),false,()->checkUpdates(true)));
  LinearLayout bottom=row();bottom.setPadding(side(),dp(12),side(),0);
  bottom.addView(pill(Lang.t("Выйти"),false,()->YoruUi.leave(this,"anime365",()->{try{Api.saveToken(this,"");}catch(Exception ignored){}showTab(0);})));
  body.addView(bottom);
  versionFooter(body);
  if(tv)toggle.post(toggle::requestFocus);
 }
 // Нажимаемая строка-карточка: название и стрелка.
 View linkRow(LinearLayout body,String title,Runnable click){
  LinearLayout r=row();r.setId(View.generateViewId());r.setPadding(dp(16),dp(14),dp(12),dp(14));r.setClickable(true);r.setFocusable(true);r.setDefaultFocusHighlightEnabled(false);r.setContentDescription(title);
  r.addView(text(title,16,TEXT),new LinearLayout.LayoutParams(0,-2,1));r.addView(bold("›",16,MUTED));
  Runnable paint=()->r.setBackground(r.isFocused()&&tv?bg(0xff222a38,14,2,0xffffffff):bg(ROW,14,1,STROKE));paint.run();
  r.setOnFocusChangeListener((v,f)->paint.run());r.setOnClickListener(v->click.run());
  LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-1,-2);lp.setMargins(side(),0,side(),dp(12));body.addView(r,lp);return r;
 }
 LinearLayout panel(LinearLayout body){LinearLayout p=column();p.setPadding(dp(16),dp(14),dp(16),dp(14));p.setBackground(bg(ROW,14,1,STROKE));LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-1,-2);lp.setMargins(side(),0,side(),dp(12));body.addView(p,lp);return p;}
 // Серверы подписаны по порядку в списке: после проверки «Сервер 1» — самый быстрый.
 View serverRow(int number,String host,double mbit,String error){
  LinearLayout r=row();r.setPadding(0,dp(6),0,dp(6));
  r.addView(text(Lang.t("Сервер {}",number),15,TEXT),new LinearLayout.LayoutParams(-2,-2));
  if(host.equals(Servers.best(this))){TextView b=bold(Lang.t("лучший"),11,ON_ACCENT);b.setPadding(dp(6),dp(1),dp(6),dp(1));b.setBackground(bg(SCORE_HIGH,999));LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-2,-2);lp.leftMargin=dp(8);r.addView(b,lp);}
  r.addView(new View(this),new LinearLayout.LayoutParams(0,1,1));
  TextView s=bold(mbit>=0?Lang.t("{} Мбит/с",Math.round(mbit)):error==null?"—":error,14,mbit<0?DANGER:mbit>=25?SCORE_HIGH:mbit>=8?SCORE_MID:SCORE_LOW);r.addView(s);
  return r;
 }
 // ───────────── Обновления с GitHub ─────────────
 Updater.Release pendingUpdate,available;
 // Найденное обновление остаётся кнопкой в верхней панели ТВ, даже если нажали «Позже».
 void checkUpdates(boolean manual){io.execute(()->{try{Updater.Release r=Updater.check(this);runOnUiThread(()->{if(isFinishing())return;if(r==null){if(manual)alert(Lang.t("У вас последняя версия — {}",Updater.current(this)));return;}boolean fresh=available==null||!available.version.equals(r.version);available=r;if(tv)renderTabs();if(manual||fresh)offerUpdate(r);});}catch(Exception e){if(manual)runOnUiThread(()->alert(e.getMessage()));}});}
 void offerUpdate(Updater.Release r){
  String notes=r.notes.isEmpty()?"":"\n\n"+(r.notes.length()>1200?r.notes.substring(0,1200)+"…":r.notes);
  new AlertDialog.Builder(this).setTitle(Lang.t("Доступна Yoru {}",r.version)).setMessage(Lang.t("Сейчас установлена {}{}.{}",Updater.current(this),(r.size>0?Lang.t(". Размер {}",Downloads.size(r.size)):""),notes))
   .setPositiveButton(Lang.t("Обновить"),(d,w)->startUpdate(r)).setNegativeButton(Lang.t("Позже"),null).show();
 }
 void startUpdate(Updater.Release r){
  // Android один раз спрашивает разрешение на установку обновлений из приложения.
  if(!Updater.canInstall(this)){pendingUpdate=r;new AlertDialog.Builder(this).setTitle(Lang.t("Разрешите обновления")).setMessage(Lang.t("Android попросит разрешить Yoru устанавливать приложения. Это нужно один раз — потом обновления ставятся в пару нажатий.")).setPositiveButton(Lang.t("Открыть настройки"),(d,w)->{try{startActivity(Updater.permissionIntent(this));}catch(Exception e){alert(Lang.t("Откройте Настройки → Приложения → Yoru → Установка неизвестных приложений и разрешите."));}}).setNegativeButton(Lang.t("Отмена"),(d,w)->pendingUpdate=null).show();return;}
  TextView progress=text(Lang.t("Скачивание…"),15,TEXT);progress.setPadding(dp(24),dp(16),dp(24),dp(8));
  AlertDialog dialog=new AlertDialog.Builder(this).setTitle(Lang.t("Обновление до {}",r.version)).setView(progress).setCancelable(false).create();dialog.show();
  io.execute(()->{try{java.io.File apk=Updater.download(this,r,(done,total)->runOnUiThread(()->progress.setText(total>0?Lang.t("Скачано {}% · {} из {}",(done*100/total),Downloads.size(done),Downloads.size(total)):Lang.t("Скачано {}",Downloads.size(done)))));
    runOnUiThread(()->progress.setText(Lang.t("Установка…")));Updater.install(this,apk);runOnUiThread(dialog::dismiss);}
   catch(Exception e){runOnUiThread(()->{dialog.dismiss();alert(e.getMessage());});}});
 }
 // Версия у нижнего края экрана; если содержимое длиннее экрана — сразу под ним.
 void versionFooter(LinearLayout body){body.addView(new View(this),new LinearLayout.LayoutParams(1,0,1));TextView v=text(versionLabel(),13,MUTED);v.setGravity(Gravity.CENTER_HORIZONTAL);v.setPadding(side(),dp(14),side(),0);body.addView(v,new LinearLayout.LayoutParams(-1,-2));}
 String versionLabel(){return Lang.t("Yoru {} · сборка {} от {}",version(),BuildConfig.VERSION_CODE,BuildConfig.BUILD_DATE);}
 String version(){try{return getPackageManager().getPackageInfo(getPackageName(),0).versionName;}catch(Exception e){return "";}}
 void alert(String s){if(!isFinishing())new AlertDialog.Builder(this).setTitle("Yoru").setMessage(s).setPositiveButton(Lang.t("ОК"),null).show();}

 // Постер для плитки «Продолжить» на главном экране Night TV.
 void saveContinuePoster(JSONObject item){String url=item.optString("posterUrlSmall",item.optString("posterUrl"));io.execute(()->{try{Bitmap b=posters.get(url);if(b==null)b=loadPoster(url,dp(220));if(b==null)return;java.io.File tmp=new java.io.File(getFilesDir(),"continue.tmp");try(java.io.FileOutputStream out=new java.io.FileOutputStream(tmp)){b.compress(Bitmap.CompressFormat.JPEG,88,out);}tmp.renameTo(new java.io.File(getFilesDir(),"continue.jpg"));}catch(Exception ignored){}});}
 // Отладка подписчика: запускает первую серию последнего аниме с лучшим доступным качеством.
 void replaySubscriber(){SharedPreferences last=State.lastPlay(this);TextView status=new TextView(this);
  if(last.contains("translation")){try{play(new JSONObject(last.getString("item","{}")),new JSONObject(last.getString("episode","{}")),new JSONObject(last.getString("translation","{}")),status);return;}catch(Exception ignored){}}
 }
 // «Продолжить» с главного экрана Night TV: открыть последнее аниме и сразу включить ту же серию.
 void continueWatching(){try{SharedPreferences lp=State.lastPlay(this);if(!lp.contains("item"))return;JSONObject item=new JSONObject(lp.getString("item","{}")),ep=new JSONObject(lp.getString("episode","{}"));autoPlay=ep.optInt("id");if(tab!=0)showTab(0);openDetail(item,false);}catch(Exception ignored){}}

 @Override protected void onNewIntent(Intent intent){super.onNewIntent(intent);setIntent(intent);if(BuildConfig.DEBUG&&(intent.hasExtra("development_test_video")||intent.getBooleanExtra("development_test_subscriber",false)))recreate();else if(intent.getBooleanExtra("continue",false))continueWatching();else if(intent.getBooleanExtra("downloads",false))showTab(3);}
 // Складной телефон сложили или раскрыли, окно повернули или изменили: экран не пересоздаётся (история переходов
 // и место в списке остаются), а текущая страница перерисовывается под новую ширину — колонки и размеры постеров.
 // Меняется только высота (например, окно потянули вниз) — раскладка та же, страницу не трогаем.
 int shownWidthDp;
 @Override public void onConfigurationChanged(android.content.res.Configuration c){
  super.onConfigurationChanged(c);
  if(tv)return;
  boolean recolor=day(c)!=light;if(!recolor&&c.screenWidthDp==shownWidthDp)return;
  shownWidthDp=c.screenWidthDp;if(recolor){theme(c);shell();}refresh();
 }
 @Override protected void onResume(){super.onResume();active=true;if(ticker!=null){handler.removeCallbacks(ticker);handler.post(ticker);}if(Updater.due(this))checkUpdates(false);if(pendingUpdate!=null&&Updater.canInstall(this)){Updater.Release r=pendingUpdate;pendingUpdate=null;startUpdate(r);}if(!tv)io.execute(()->DownloadService.ensure(this));Yoru.listener=yoruListener;Yoru.syncLater(this);}
 @Override protected void onPause(){super.onPause();active=false;Yoru.syncLater(this);if(ticker!=null)handler.removeCallbacks(ticker);if(!stack.isEmpty()&&scroll!=null)stack.get(stack.size()-1).scrollY=scroll.getScrollY();}
 @Override protected void onActivityResult(int req,int res,Intent data){
  super.onActivityResult(req,res,data);if(req!=7||data==null)return;
  try{
   SharedPreferences last=State.lastPlay(this);JSONObject item=new JSONObject(last.getString("item","{}")),ep=new JSONObject(last.getString("episode","{}"));
   if(data.getBooleanExtra("done",false)){State.episodes(this).edit().putBoolean("done-"+ep.optInt("id"),true).apply();Downloads.watched(this,ep.optInt("id"));}
   boolean next=data.getBooleanExtra("next",false);int pick=data.getIntExtra("pick",0);
   if(pick>0){autoPlay=pick;if(current!=null&&current.optInt("id")==item.optInt("id")&&episodes!=null)refresh();else openDetail(item,false);return;}
   if(current!=null&&current.optInt("id")==item.optInt("id")&&episodes!=null){
    JSONObject n=next?nextEpisode(ep.optInt("id")):null;
    if(n!=null)autoNextAfter=ep.optInt("id");
    refresh();
   }else if(next&&tab==3&&!tv&&!downloadsManga){
    // Из «Загрузок»: следующая скачанная серия того же аниме.
    JSONArray a=Downloads.items(this);JSONObject best=null;double after=ep.optDouble("episodeInt");
    for(int i=0;i<a.length();i++){JSONObject o=a.optJSONObject(i);double n=o.optJSONObject("episode").optDouble("episodeInt");if(o.optInt("seriesId")==item.optInt("id")&&n>after&&Downloads.done(this,o.optInt("id"))&&(best==null||n<best.optJSONObject("episode").optDouble("episodeInt")))best=o;}
    refresh();if(best!=null){JSONObject b=best;handler.postDelayed(()->playDownload(b,false),500);}
   }else if(next){autoNextAfter=ep.optInt("id");openDetail(item,false);}
   else refresh();
  }catch(Exception ignored){}
 }
 @Override public boolean dispatchKeyEvent(KeyEvent e){if(manga!=null&&manga.key(e))return true;return super.dispatchKeyEvent(e);}
 @Override public void onBackPressed(){if(manga!=null&&manga.back())return;back();}
 // Статические ссылки на этот экран снимаем при закрытии: иначе старая Activity с деревом view,
 // кэшем постеров и WebView Com-X остаётся в памяти (на ТВ с 1–2 ГБ это вылеты).
 // Неудачная подгрузка серий не повторяется при каждой перерисовке главной — не чаще раза в час.
 static final Map<Integer,Long> unknownTried=new java.util.concurrent.ConcurrentHashMap<>();
 final Runnable shikiListener=this::shikiChanged,yoruListener=()->{if(active&&current==null)refresh();};
 @Override protected void onDestroy(){stopTicker();handler.removeCallbacksAndMessages(null);io.shutdownNow();
  if(Shikimori.listener==shikiListener)Shikimori.listener=null;if(Yoru.listener==yoruListener)Yoru.listener=null;Manga.Comx.detach(this);
  super.onDestroy();}
}
