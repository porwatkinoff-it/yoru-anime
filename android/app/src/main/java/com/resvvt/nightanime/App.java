package com.resvvt.nightanime;
import android.app.Application;
import android.content.Context;
import android.content.res.Configuration;

public class App extends Application {
 @Override protected void attachBaseContext(Context c){super.attachBaseContext(c);Lang.load(c,c.getResources().getConfiguration());}
 @Override public void onConfigurationChanged(Configuration c){super.onConfigurationChanged(c);Lang.load(this,c);}
}
