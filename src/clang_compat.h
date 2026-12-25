#pragma once
#if defined(__clang__)
# if __has_warning("-Wnontrivial-memcall")
#  pragma clang diagnostic warning "-Wnontrivial-memcall"
# endif
#endif
