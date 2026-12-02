package app.kadr.android.ui

import android.graphics.Bitmap
import android.util.LruCache
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import app.kadr.android.data.LocalRepository
import app.kadr.android.data.PostMedia
import coil3.SingletonImageLoader
import coil3.request.ImageRequest
import coil3.request.SuccessResult
import coil3.request.allowHardware
import coil3.toBitmap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

private object MediaBlurCache {
    val images=object:LruCache<String,Bitmap>(16*1024*1024){override fun sizeOf(key:String,value:Bitmap)=value.allocationByteCount}
    fun blur(source:Bitmap):Bitmap {
        val ratio=minOf(1f,320f/maxOf(source.width,source.height))
        val image=Bitmap.createScaledBitmap(source,(source.width*ratio).toInt().coerceAtLeast(1),(source.height*ratio).toInt().coerceAtLeast(1),true)
        val width=image.width;val height=image.height;var pixels=IntArray(width*height)
        image.getPixels(pixels,0,width,0,0,width,height);if(image!==source)image.recycle()
        val radius=4;val divisor=radius*2+1
        repeat(3){for(horizontal in listOf(true,false)){
            val output=IntArray(pixels.size);val lines=if(horizontal)height else width;val length=if(horizontal)width else height
            fun index(line:Int,position:Int)=if(horizontal)line*width+position.coerceIn(0,length-1)else position.coerceIn(0,length-1)*width+line
            for(line in 0 until lines){var red=0;var green=0;var blue=0
                fun add(position:Int,sign:Int){val color=pixels[index(line,position)];red+=((color shr 16)and 255)*sign;green+=((color shr 8)and 255)*sign;blue+=(color and 255)*sign}
                for(position in -radius..radius)add(position,1)
                for(position in 0 until length){output[index(line,position)]=0xff000000.toInt() or ((red/divisor)shl 16) or ((green/divisor)shl 8) or (blue/divisor);add(position-radius,-1);add(position+radius+1,1)}
            };pixels=output
        }}
        return Bitmap.createBitmap(pixels,width,height,Bitmap.Config.ARGB_8888)
    }
}

/** One cached poster blur; compatible with Android 8–11 and no second video decoder. */
@Composable internal fun MediaBackdrop(item:PostMedia,repository:LocalRepository,modifier:Modifier=Modifier) {
    val context=LocalContext.current;val uri=repository.mediaUri(item)
    val local=java.io.File(repository.mediaDirectory,item.file)
    // Signed URLs rotate during sync; immutable asset names identify the actual pixels.
    val key="${item.kind}:${item.file}:${local.lastModified()}:${local.length()}"
    val image by produceState<Bitmap?>(MediaBlurCache.images[key],key,uri) {
        value=MediaBlurCache.images[key]
        if(value!=null)return@produceState
        val source=if(item.kind=="video")Posters.load(context,uri)else {
            val result=SingletonImageLoader.get(context).execute(ImageRequest.Builder(context).data(uri).size(320).allowHardware(false).build())
            (result as? SuccessResult)?.image?.toBitmap()
        }
        if(source!=null)value=withContext(Dispatchers.Default){MediaBlurCache.blur(source).also{MediaBlurCache.images.put(key,it)}}
    }
    image?.let{Image(it.asImageBitmap(),null,modifier,contentScale=ContentScale.Crop)} ?: androidx.compose.foundation.layout.Box(modifier.background(Color(0xff17191f)))
}
