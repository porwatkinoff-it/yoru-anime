package com.resvvt.nightanime;
import android.graphics.*;
import android.text.*;
import android.text.style.ReplacementSpan;

// Значки внутри надписей и кнопок. Символы шрифта (▶ ↓ ‹ ✓ …) на каждом телефоне выглядят по-своему, поэтому рисуем их
// линиями — как значки вкладок. Цвет и размер значок берёт у надписи, так что фокус и состояние перекрашивать отдельно не нужно.
final class Icons {
 private static final String ALL="‹›⌄▶Ⅱ↓↑↗＋✓✕↻≡";
 static CharSequence of(CharSequence s){
  if(s==null)return "";SpannableString b=null;
  for(int i=0;i<s.length();i++)if(ALL.indexOf(s.charAt(i))>=0){if(b==null)b=new SpannableString(s);b.setSpan(new Icon(s.charAt(i)),i,i+1,Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);}
  return b==null?s:b;
 }
 private static final class Icon extends ReplacementSpan{
  final char kind;final Path path=new Path();final Paint line=new Paint(Paint.ANTI_ALIAS_FLAG);
  Icon(char kind){this.kind=kind;line.setStrokeCap(Paint.Cap.ROUND);line.setStrokeJoin(Paint.Join.ROUND);}
  private static float box(Paint p){return p.getTextSize()*1.15f;}
  @Override public int getSize(Paint p,CharSequence t,int start,int end,Paint.FontMetricsInt fm){if(fm!=null)p.getFontMetricsInt(fm);return Math.round(box(p));}
  @Override public void draw(Canvas c,CharSequence t,int start,int end,float x,int top,int y,int bottom,Paint p){
   // Сетка 24×24; середина значка — на середине высоты прописных букв.
   float k=box(p)/24f;path.reset();boolean fill=false;
   switch(kind){
    case '‹':go(15,5);to(8,12);to(15,19);break;
    case '›':go(9,5);to(16,12);to(9,19);break;
    case '⌄':go(6,9.5f);to(12,15.5f);to(18,9.5f);break;
    case '▶':fill=true;go(7.5f,5);to(7.5f,19);to(19,12);path.close();break;
    case 'Ⅱ':fill=true;path.addRect(7,5.5f,10,18.5f,Path.Direction.CW);path.addRect(14,5.5f,17,18.5f,Path.Direction.CW);break;
    case '↓':go(12,4);to(12,15);go(7,10.5f);to(12,15.5f);to(17,10.5f);go(5,20);to(19,20);break;
    case '↑':go(12,19);to(12,5);go(6.5f,10.5f);to(12,5);to(17.5f,10.5f);break;
    case '↗':go(7,17);to(17,7);go(9,7);to(17,7);to(17,15);break;
    case '＋':go(12,5);to(12,19);go(5,12);to(19,12);break;
    case '✓':go(5,12.5f);to(9.5f,17);to(19,7.5f);break;
    case '✕':go(6,6);to(18,18);go(18,6);to(6,18);break;
    case '≡':go(4,7);to(20,7);go(7.5f,12);to(16.5f,12);go(10.5f,17);to(13.5f,17);break;
    default:path.addArc(5,5,19,19,-40,290);go(18,4);to(17.8f,8);to(13.8f,7.8f);
   }
   line.setColor(p.getColor());line.setStyle(fill?Paint.Style.FILL_AND_STROKE:Paint.Style.STROKE);line.setStrokeWidth(fill?1.5f:2.2f);
   c.save();c.translate(x,y-p.getTextSize()*.355f-12*k);c.scale(k,k);c.drawPath(path,line);c.restore();
  }
  private void go(float x,float y){path.moveTo(x,y);}
  private void to(float x,float y){path.lineTo(x,y);}
 }
}
