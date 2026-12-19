int renderSong(const char*,const char*,const char*,bool);
int main(){
 if(renderSong(".","{}","test.wav",false)!=1)return 1;
 return renderSong(".",R"({"caption":"test","duration":10})","test.wav",true)==2?0:2;
}
