#pragma once
#import <Foundation/Foundation.h>
// Main-thread UI interface, background metadata enumeration only.
void RROMetadataExportStart(void);
const char* RROMetadataExportStatus(void);
NSURL* RROMetadataExportURL(void);
