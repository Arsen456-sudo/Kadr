package app.kadr.android.ui

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.Matrix
import java.io.File

/** Sharp image, sampled palette and blur share EXIF orientation. */
internal object ProfileBitmap {
    fun decode(file:File?,bytes:ByteArray?,maximum:Int):Bitmap? {
        if(file?.exists()!=true && bytes==null)return null
        if(android.os.Build.VERSION.SDK_INT>=28) {
            val source=if(file?.exists()==true)ImageDecoder.createSource(file)else ImageDecoder.createSource(java.nio.ByteBuffer.wrap(bytes!!))
            return ImageDecoder.decodeBitmap(source){decoder,info,_->
                decoder.allocator=ImageDecoder.ALLOCATOR_SOFTWARE
                val ratio=minOf(1f,maximum.toFloat()/maxOf(info.size.width,info.size.height))
                decoder.setTargetSize((info.size.width*ratio).toInt().coerceAtLeast(1),(info.size.height*ratio).toInt().coerceAtLeast(1))
            }
        }
        fun stream()=if(file?.exists()==true)file.inputStream()else bytes!!.inputStream()
        val bounds=BitmapFactory.Options().apply{inJustDecodeBounds=true};stream().use{BitmapFactory.decodeStream(it,null,bounds)}
        var sample=1;while(maxOf(bounds.outWidth,bounds.outHeight)/sample>maximum)sample*=2
        val bitmap=stream().use{BitmapFactory.decodeStream(it,null,BitmapFactory.Options().apply{inSampleSize=sample})} ?: return null
        val orientation=runCatching{stream().use{android.media.ExifInterface(it).getAttributeInt(android.media.ExifInterface.TAG_ORIENTATION,1)}}.getOrDefault(1)
        val matrix=Matrix()
        when(orientation){2->matrix.setScale(-1f,1f);3->matrix.setRotate(180f);4->matrix.setScale(1f,-1f);5->{matrix.setRotate(90f);matrix.postScale(-1f,1f)};6->matrix.setRotate(90f);7->{matrix.setRotate(270f);matrix.postScale(-1f,1f)};8->matrix.setRotate(270f)}
        return if(orientation in 2..8)Bitmap.createBitmap(bitmap,0,0,bitmap.width,bitmap.height,matrix,true).also{if(it!==bitmap)bitmap.recycle()}else bitmap
    }
}
