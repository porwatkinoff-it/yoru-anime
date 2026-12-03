package com.resvvt.nightanime;

import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.net.Uri;
import android.os.Build;
import android.os.Process;
import android.util.Log;
import java.io.File;
import java.io.FileOutputStream;
import java.util.ArrayList;
import java.util.Arrays;
import org.videolan.libvlc.LibVLC;
import org.videolan.libvlc.Media;
import org.videolan.libvlc.MediaPlayer;

/**
 * libvlc 3.7 ищет шрифты через fontconfig и при первом показе видео десятки секунд строит их кэш —
 * всё это время на экране крутится загрузка. Здесь кэш строится заранее, в фоне: VLC без экрана и звука
 * «показывает» крошечную картинку. Одного создания LibVLC мало, шрифты ищет только вывод видео.
 * Повторяется после обновления системы или приложения и если кэш удалён.
 */
final class FontCache {
 private static final String TAG = "NightAnimeFonts";
 private static final long LIMIT_MS = 180_000;
 private static boolean started;
 private static final java.util.concurrent.CountDownLatch done = new java.util.concurrent.CountDownLatch(1);

 static synchronized void warm(Context context) {
  if (started) return;
  started = true;
  Context app = context.getApplicationContext();
  Thread t = new Thread(() -> { try { build(app); } finally { done.countDown(); } }, "font-cache");
  t.setDaemon(true);
  t.start();
 }

 /** Плеер ждёт подготовку, а не ищет шрифты вторым потоком: вдвоём они только мешают друг другу. Не вызывать из главного потока. */
 static void await(Context context) {
  warm(context);
  try { done.await(LIMIT_MS + 20_000, java.util.concurrent.TimeUnit.MILLISECONDS); } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
 }

 private static boolean exists(Context c) {
  String[] names = new File(c.getDir("vlc", Context.MODE_PRIVATE), ".cache/fontconfig").list();
  if (names != null) for (String n : names) if (n.contains(".cache-")) return true;
  return false;
 }

 private static void build(Context c) {
  // Не BACKGROUND: такие потоки Android держит на одном-двух ядрах, а плеер может ждать.
  Process.setThreadPriority(5);
  SharedPreferences prefs = c.getSharedPreferences("font-cache", Context.MODE_PRIVATE);
  LibVLC vlc = null;
  MediaPlayer player = null;
  File picture = new File(c.getCacheDir(), "font-cache.png");
  try {
   String key = BuildConfig.VERSION_CODE + "|" + Build.FINGERPRINT;
   if (key.equals(prefs.getString("key", "")) && exists(c)) return;
   long begin = System.currentTimeMillis();
   Bitmap bitmap = Bitmap.createBitmap(64, 64, Bitmap.Config.ARGB_8888);
   try (FileOutputStream out = new FileOutputStream(picture)) { bitmap.compress(Bitmap.CompressFormat.PNG, 100, out); }
   vlc = new LibVLC(c, new ArrayList<>(Arrays.asList("--vout=dummy", "--no-audio", "--no-video-title-show")));
   player = new MediaPlayer(vlc);
   // Вывод создан — значит, шрифты уже найдены и кэш записан.
   final java.util.concurrent.CountDownLatch shown = new java.util.concurrent.CountDownLatch(1);
   player.setEventListener(e -> { if (e.type == MediaPlayer.Event.Vout || e.type == MediaPlayer.Event.EncounteredError || e.type == MediaPlayer.Event.EndReached) shown.countDown(); });
   Media media = new Media(vlc, Uri.fromFile(picture));
   media.setHWDecoderEnabled(false, false);
   media.addOption(":image-duration=5");
   player.setMedia(media);
   media.release();
   player.play();
   shown.await(LIMIT_MS, java.util.concurrent.TimeUnit.MILLISECONDS);
   boolean ok = exists(c);
   if (ok) prefs.edit().putString("key", key).apply();
   Log.i(TAG, "font cache ok=" + ok + " ms=" + (System.currentTimeMillis() - begin));
  } catch (Throwable e) {
   Log.w(TAG, "font cache failed", e);
  } finally {
   try { if (player != null) { player.setEventListener(null); player.stop(); player.release(); } } catch (Throwable ignored) {}
   try { if (vlc != null) vlc.release(); } catch (Throwable ignored) {}
   picture.delete();
  }
 }
}
