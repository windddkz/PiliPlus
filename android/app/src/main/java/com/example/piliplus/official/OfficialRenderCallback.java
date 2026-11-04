package com.example.piliplus.official;

import android.opengl.GLES20;
import android.util.Log;
import java.lang.reflect.Field;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.util.Collection;
import java.util.Collections;
import java.util.IdentityHashMap;
import java.util.Set;

final class OfficialRenderCallback {
    static Object wrap(ClassLoader loader, Object render) throws ReflectiveOperationException {
        String base = "tv.danmaku.ijk.media.player.render.";
        Class<?> callback = loader.loadClass(base + "IExternalRenderCallback");
        Method cacheGetter = loader.loadClass(base + "core.BiliRenderContext")
                .getMethod("sharedFramebufferCache");
        Class<?> cacheType = loader.loadClass(base + "cache.BiliFrameBufferCache");
        Field lock = field(cacheType, "_lock");
        Field[] lists = {field(cacheType, "_fbo_works"),
                field(cacheType, "_fbo_local_list"), field(cacheType, "_fbo_recycles")};
        Method destroy = loader.loadClass(base + "core.BiliFrameBuffer").getMethod("destroy");
        Field oesFilter = field(render.getClass(), "mOESRetrieval");
        Field curveTexture = field(loader.loadClass(base + "filter.BiliOESRetrieval"), "gtmCurveTextureID");
        Method outputBuffer = loader.loadClass(base + "core.BiliRenderOutput").getMethod("getOutputFrameBuffer");
        return Proxy.newProxyInstance(loader, new Class<?>[] {callback}, (proxy, method, args) -> {
            if (method.getDeclaringClass() == Object.class) {
                switch (method.getName()) {
                    case "equals": return proxy == args[0];
                    case "hashCode": return System.identityHashCode(proxy);
                    case "toString": return "PiliPlusRenderCallback";
                }
            }
            Set<Object> buffers = Collections.emptySet();
            int texture = 0;
            if (method.getName().equals("onSurfaceDestroyed")) {
                buffers = Collections.newSetFromMap(new IdentityHashMap<>());
                try {
                    Object cache = cacheGetter.invoke(null);
                    if (cache != null) {
                        synchronized (lock.get(cache)) {
                            for (Field list : lists) buffers.addAll((Collection<?>) list.get(cache));
                        }
                    }
                } catch (ReflectiveOperationException failure) {
                    Log.w("OfficialRenderCallback", "Cannot collect framebuffers", failure);
                }
                try {
                    Object oes = oesFilter.get(render);
                    if (oes != null) {
                        // OES allocates its output directly, outside BiliFrameBufferCache.
                        buffers.add(outputBuffer.invoke(oes));
                        texture = curveTexture.getInt(oes);
                        curveTexture.setInt(oes, 0);
                    }
                } catch (ReflectiveOperationException failure) {
                    Log.w("OfficialRenderCallback", "Cannot collect OES resources", failure);
                }
            }
            try {
                return method.invoke(render, args);
            } catch (InvocationTargetException failure) {
                throw failure.getCause();
            } finally {
                // 9.14 drops live/cached FBOs; our retained EGL context outlives this window.
                for (Object buffer : buffers) {
                    if (buffer == null) continue;
                    try {
                        destroy.invoke(buffer);
                    } catch (ReflectiveOperationException failure) {
                        Log.w("OfficialRenderCallback", "Cannot release framebuffer", failure);
                    }
                }
                if (texture > 0) GLES20.glDeleteTextures(1, new int[] {texture}, 0);
            }
        });
    }

    private static Field field(Class<?> type, String name) throws NoSuchFieldException {
        Field field = type.getDeclaredField(name);
        field.setAccessible(true);
        return field;
    }
}
