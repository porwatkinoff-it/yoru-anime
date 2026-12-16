package com.resvvt.nightanime;
import java.io.*;

// Синхронизация с приставкой через _nightanime._tcp отключена в 2.3.12: история идёт через аккаунт Yoru.
// Здесь остался только общий помощник для чтения ответов сервера.
final class Sync {
 static byte[] readAll(InputStream in)throws IOException{ByteArrayOutputStream b=new ByteArrayOutputStream();byte[] buf=new byte[16384];int n;while((n=in.read(buf))!=-1){if(b.size()+n>4*1024*1024)throw new IOException("too large");b.write(buf,0,n);}return b.toByteArray();}
}
