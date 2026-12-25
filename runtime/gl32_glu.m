/* glu32.dll for 32-bit programs. macOS ships OpenGL but no GLU, and the legacy games that ask for it (KOTOR's
   Odyssey engine, among others) only need the three projection / mipmap / error helpers below, so they are
   implemented here on top of the core GL that w64/glcore.h already provides. Everything is 32-bit like the rest of
   the runtime: gluPerspective's four GLdouble arrive as eight stack dwords, and the string gluErrorString hands
   back is copied below 4 GB where the program can reach it (the same trick gl32.m uses for GL's own strings). */
#include "pe2.h"
#include "w32heap.h"
#include <math.h>
#include "../w64/glcore.h"

/* the GLU error codes, from glu.h (macOS has no GLU to define them) */
#define GLU_NO_ERROR           0
#define GLU_INVALID_ENUM       100900
#define GLU_INVALID_VALUE      100901
#define GLU_OUT_OF_MEMORY      100902
#define GLU_INVALID_OPERATION  100903

/* internal-format values for glTexImage2D. These are the canonical OpenGL enums the macOS GL these calls reach
   expects; glcore.h's own G_* names carry different values, so the numbers are spelled out here rather than
   borrowed from a name that means something else. */
#define GLU_IFMT_LUMINANCE        0x1909   /* GL_LUMINANCE */
#define GLU_IFMT_LUMINANCE_ALPHA  0x190A   /* GL_LUMINANCE_ALPHA */
#define GLU_IFMT_RGB              0x1903   /* GL_RGB */
#define GLU_IFMT_RGBA             0x1907   /* GL_RGBA */

static const double kGluPi = 3.14159265358979323846;

/* read a GLdouble the program pushed: two consecutive stack dwords, little-endian */
static inline double glu_d(const uint32_t *p) { double d; memcpy(&d, p, 8); return d; }

/* gluErrorString returns a pointer to a static string. The program reads it as a 32-bit guest address, so each one
   is copied into low memory once and cached, exactly as gl32.m does for the strings GL returns. */
static uint32_t glu_lowstr(const char *s) {
    static struct { const char *h; uint32_t lo; } t[16]; static int n;
    static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
    pthread_mutex_lock(&mu);
    for (int i = 0; i < n; i++) if (t[i].h == s) { uint32_t r = t[i].lo; pthread_mutex_unlock(&mu); return r; }
    uint32_t k = (uint32_t)(strlen(s) + 1);
    char *lo = (char *)lo_alloc(k, 0); memcpy(lo, s, k);
    if (n < 16) { t[n].h = s; t[n].lo = (uint32_t)(uintptr_t)lo; n++; }
    pthread_mutex_unlock(&mu);
    return (uint32_t)(uintptr_t)lo;
}

/* gluPerspective(fovy, aspect, zNear, zFar): set the projection matrix to a perspective frustum derived from the
   vertical field of angle, the same thing the real GLU does with glFrustum. Four GLdouble = eight dwords. */
NATIVE(glu32, gluPerspective, 8) {
    double fovy   = glu_d(&a[0]);
    double aspect = glu_d(&a[2]);
    double zNear  = glu_d(&a[4]);
    double zFar   = glu_d(&a[6]);
    double top    = zNear * tan(fovy * kGluPi / 360.0);   /* half the field of angle, in radians */
    double right  = top * aspect;
    glFrustum(-right, right, -top, top, zNear, zFar);
    return GLU_NO_ERROR;
}

/* gluBuild2DMipmaps(target, components, width, height, format, type, data): upload the base image to the bound
   texture and let the driver build the rest of the chain. Seven 32-bit arguments, the data pointer last. */
NATIVE(glu32, gluBuild2DMipmaps, 7) {
    GLenum         target  = a[0];
    GLint          comps   = (GLint)a[1];
    GLsizei        width   = (GLsizei)a[2];
    GLsizei        height  = (GLsizei)a[3];
    GLenum         format  = a[4];
    GLenum         type    = a[5];
    const GLvoid  *data    = P(a[6]);
    if (!width || !height || !data) return GLU_INVALID_VALUE;
    /* the second argument is a component count (1..4) for the usual callers; map it to an internal format. Anything
       outside that range is already an internal-format enum and is passed straight through. */
    GLint ifmt;
    switch (comps) {
        case 1:  ifmt = GLU_IFMT_LUMINANCE;        break;
        case 2:  ifmt = GLU_IFMT_LUMINANCE_ALPHA;  break;
        case 3:  ifmt = GLU_IFMT_RGB;              break;
        case 4:  ifmt = GLU_IFMT_RGBA;             break;
        default: ifmt = comps;               break;   /* already an internal-format enum */
    }
    glTexImage2D(target, 0, ifmt, width, height, 0, format, type, data);
    glGenerateMipmap(target);
    return GLU_NO_ERROR;
}

/* gluErrorString(error): a short description of a GLU error code, as a guest-visible string. */
NATIVE(glu32, gluErrorString, 1) {
    switch (a[0]) {
        case GLU_NO_ERROR:          return glu_lowstr("no error");
        case GLU_INVALID_ENUM:      return glu_lowstr("invalid enumerated parameter");
        case GLU_INVALID_VALUE:     return glu_lowstr("invalid value");
        case GLU_OUT_OF_MEMORY:     return glu_lowstr("out of memory");
        case GLU_INVALID_OPERATION: return glu_lowstr("invalid operation");
        default:                    return glu_lowstr("unknown GLU error");
    }
}
