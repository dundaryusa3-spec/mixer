#include <zlib.h>
#include <stdio.h>
#include <stdint.h>
static inline int unpackIPA(const unsigned char *p, unsigned count, unsigned size, unsigned crc, int method, const char *path) {
 if(count<4 || size<4 || size>1073741824 || (method!=8 && method!=0)) return 0;
 FILE *f=fopen(path,"wbx"); if(!f) return 0;
 unsigned char buf[32768]; z_stream s={0}; s.next_in=(Bytef *)p; s.avail_in=count;
 int good=0, ready=0; unsigned out=0; uLong check=crc32(0,NULL,0);
 if(method==8){if(inflateInit2(&s,-MAX_WBITS)!=Z_OK) goto end; ready=1;}
 do{
  int code=Z_STREAM_END; unsigned n=0;
  if(method==8){
   s.next_out=buf; s.avail_out=sizeof buf; code=inflate(&s,Z_NO_FLUSH);
   if(code!=Z_OK && code!=Z_STREAM_END) break;
   n=sizeof buf-s.avail_out;
  }else{
   n=s.avail_in>sizeof buf?sizeof buf:s.avail_in;
   for(unsigned i=0;i<n;i++)buf[i]=s.next_in[i];
   s.next_in+=n; s.avail_in-=n; if(s.avail_in)code=Z_OK;
  }
  if(n>size-out || (!out && (n<4 || buf[0]!='P'||buf[1]!='K'||buf[2]!=3||buf[3]!=4))) break;
  if(fwrite(buf,1,n,f)!=n)break;
  out+=n; check=crc32(check,buf,n);
  if(code==Z_STREAM_END){ good=out==size && check==crc && !s.avail_in;break; }
 }while(1);
end:
 if(ready)inflateEnd(&s);
 if(fclose(f))good=0;
 if(!good)remove(path);
 return good;
}
