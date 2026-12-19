#ifdef __cplusplus
extern "C" {
#endif
#include <stdbool.h>
int renderSong(const char *folder,const char *json,const char *destination,bool thinking,const char *source,const char *reference,const char *adapter);
void cancelMixer(void);
void resetMixer(void);
int mixerStage(void);

#ifdef __cplusplus
}
#endif
#include "Kernel/Studio.h"
