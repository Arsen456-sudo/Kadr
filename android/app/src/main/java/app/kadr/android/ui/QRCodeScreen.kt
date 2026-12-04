@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.kadr.android.ui

import app.kadr.android.L


import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas as NativeCanvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.LinearGradient
import android.graphics.Shader
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import app.kadr.android.KadrViewModel
import app.kadr.android.data.*
import com.google.zxing.*
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import kotlinx.coroutines.*
import java.io.File
import kotlin.math.*

internal object QRArtwork {
    val palettes=listOf(0x5C3891 to 0x1A1F47,0x08597A to 0x0A1A42,0x1F6E5C to 0x1F1F52,0x8C4247 to 0x331A3D,0x214BA8 to 0x141E50,0x6955A6 to 0x34325F,0xA7632A to 0x51263E,0x286F69 to 0x153E50,0x434C5B to 0x151C2B,0x943A57 to 0x3E1D40,0xA45A70 to 0x5B3A6C,0x174653 to 0x101D37,0x537A9E to 0x172A50,0x7D527C to 0x284F42,0xB36C3C to 0x6B3157,0x9C5632 to 0x39293E)
    val names get()=listOf(L("Сутінки"),L("Океан"),L("Аврора"),L("Персик"),L("Сапфір"),L("Лаванда"),L("Манго"),L("М’ята"),L("Графіт"),L("Рубін"),L("Світанок"),L("Північ"),L("Зима"),L("Весна"),L("Літо"),L("Осінь"))
    val patterns get()=listOf(L("Чистий"),L("Орбіти"),L("Хвилі"),L("Крапки"),L("Сітка"),L("Діагоналі"),L("Кільця"),L("Сузір’я"),L("Промені"),L("Пелюстки"),L("Мозаїка"),L("Контури"))
    fun colors(style:QRStyle):Pair<Int,Int> {
        val defaults=palettes[style.palette.coerceIn(palettes.indices)]
        fun color(hex:String?,fallback:Int):Int=0xff000000.toInt() or (hex?.takeIf{Regex("[a-fA-F0-9]{6}").matches(it)}?.toInt(16) ?: fallback)
        return color(style.gradientStart,defaults.first) to color(style.gradientEnd,defaults.second)
    }
    fun background(canvas:NativeCanvas,w:Float,h:Float,style:QRStyle) {
        val colors=colors(style);val paint=Paint(Paint.ANTI_ALIAS_FLAG)
        paint.shader=LinearGradient(0f,0f,w,h,colors.first,colors.second,Shader.TileMode.CLAMP);canvas.drawRect(0f,0f,w,h,paint);paint.shader=null
        paint.color=0x24ffffff;paint.style=Paint.Style.STROKE;paint.strokeWidth=max(1f,w/390f)
        val path=Path();val u=w/390f
        when(style.pattern) {
            1->for(i in 1..8){val r=i*w*.22f;path.addOval(RectF(-r,h*.25f-r,r,h*.25f+r),Path.Direction.CW)}
            2->for(i in 0..12){val y=i*h/10;path.moveTo(-20*u,y);path.cubicTo(w*.3f,y-100*u,w*.7f,y+180*u,w+20*u,y+100*u)}
            3->{paint.style=Paint.Style.FILL;for(x in 0..12)for(y in 0..26)canvas.drawCircle(x*w/12,y*h/26,2*u,paint)}
            4->{for(i in 0..12){path.moveTo(i*w/12,0f);path.lineTo(i*w/12,h)};for(i in 0..26){path.moveTo(0f,i*h/26);path.lineTo(w,i*h/26)}}
            5->for(i in -20..30){path.moveTo(i*w/10,0f);path.lineTo(i*w/10+h,h)}
            6->for(x in 0..4)for(y in 0..9){val r=w*.13f;path.addCircle(x*w/4,y*h/9,r,Path.Direction.CW)}
            7->{for(i in 0..55){val x=((i*71)%389)/390f*w;val y=((i*137)%839)/840f*h;path.addCircle(x,y,2*u,Path.Direction.CW);if(i%3==0){path.moveTo(x,y);path.lineTo(x+w*.15f,y+h*.06f)}}}
            8->for(i in 0..24){val a=i*Math.PI/12;path.moveTo(w*.5f,h*.3f);path.lineTo((w*.5+cos(a)*h).toFloat(),(h*.3+sin(a)*h).toFloat())}
            9->for(i in 0..16){val a=i*Math.PI/8;canvas.save();canvas.rotate((a*180/Math.PI).toFloat(),w*.5f,h*.4f);canvas.drawOval(RectF(w*.43f,h*.4f-w*.6f,w*.57f,h*.4f),paint);canvas.restore()}
            10->for(x in 0..6)for(y in 0..13){val side=w/6;path.addRoundRect(RectF(x*side+4*u,y*side+4*u,(x+1)*side-4*u,(y+1)*side-4*u),12*u,12*u,Path.Direction.CW)}
            11->for(i in 0..18){val inset=i*22*u;path.addRoundRect(RectF(-w*.4f+inset,h*.1f+inset,w*1.4f-inset,h*.9f-inset),w*.4f,w*.4f,Path.Direction.CW)}
        }
        if(style.pattern!=3)canvas.drawPath(path,paint)
    }
    fun code(handle:String,rounded:Boolean):Bitmap {
        val matrix=MultiFormatWriter().encode("kadr://profile/$handle",BarcodeFormat.QR_CODE,0,0,mapOf(EncodeHintType.MARGIN to 4,EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.H))
        val image=Bitmap.createBitmap(960,960,Bitmap.Config.ARGB_8888);val canvas=NativeCanvas(image);canvas.drawColor(android.graphics.Color.WHITE)
        val paint=Paint(Paint.ANTI_ALIAS_FLAG).apply{color=android.graphics.Color.BLACK}
        val step=960f/matrix.width
        val eyes=listOf(4 to 4,(matrix.width-11) to 4,4 to (matrix.height-11))
        for(y in 0 until matrix.height)for(x in 0 until matrix.width) {
            if(!matrix[x,y] || rounded&&eyes.any{(a,b)->x in a until a+7&&y in b until b+7})continue
            val r=if(rounded)step*.28f else 0f;canvas.drawRoundRect(RectF(x*step,y*step,(x+1)*step+.1f,(y+1)*step+.1f),r,r,paint)
        }
        if(rounded)for((x,y)in eyes) {
            paint.color=android.graphics.Color.BLACK;canvas.drawRoundRect(RectF(x*step,y*step,(x+7)*step,(y+7)*step),step*1.5f,step*1.5f,paint)
            paint.color=android.graphics.Color.WHITE;canvas.drawRoundRect(RectF((x+1)*step,(y+1)*step,(x+6)*step,(y+6)*step),step,step,paint)
            paint.color=android.graphics.Color.BLACK;canvas.drawRoundRect(RectF((x+2)*step,(y+2)*step,(x+5)*step,(y+5)*step),step*.65f,step*.65f,paint)
        }
        return image
    }
}

@Composable fun QrScreen(vm:KadrViewModel,state:AppState,profile:Profile?,back:()->Unit,openProfile:(String)->Unit) {
    if(profile==null){FloatingPage(L("QR-код"),back){EmptyMessage(L("Нічого не знайдено"),L("Профіль"))};return}
    val runtime by RemoteGovernance.runtime.collectAsState()
    val context=LocalContext.current;val scope=rememberCoroutineScope();val own=profile.id==state.activeID
    var style by remember(profile.id){mutableStateOf(if(own)state.studio.qrAppearance ?: QRStyle() else QRStyle())}
    var menu by remember{mutableStateOf<String?>(null)}
    val code by produceState<Bitmap?>(null,profile.handle,style.roundedEyes){value=withContext(Dispatchers.Default){QRArtwork.code(profile.handle,style.roundedEyes)}}
    fun update(value:QRStyle){style=value;if(own)vm.act{changeStudio{it.copy(qrAppearance=value)}}}
    fun resolve(raw:String?) {val handle=ProfileLinks.handle(raw);if(handle==null){vm.notice.value=L("Це не QR-код профілю Кадру");return};scope.launch{try{val person=vm.resolveProfile(handle);if(person!=null)openProfile(person.id)else vm.notice.value=L("Нічого не знайдено")}catch(failure:Exception){if(failure is CancellationException)throw failure;vm.reportFailure(failure)}}}
    val fromPhoto=rememberLauncherForActivityResult(ActivityResultContracts.GetContent()){uri->uri?.let{scope.launch{try{val result=withContext(Dispatchers.Default){
        val bounds=android.graphics.BitmapFactory.Options().apply{inJustDecodeBounds=true};context.contentResolver.openInputStream(it)?.use{input->android.graphics.BitmapFactory.decodeStream(input,null,bounds)}
        var sample=1;while(max(bounds.outWidth,bounds.outHeight)/sample>2048)sample*=2
        val bitmap=context.contentResolver.openInputStream(it)?.use{input->android.graphics.BitmapFactory.decodeStream(input,null,android.graphics.BitmapFactory.Options().apply{inSampleSize=sample})} ?: error(L("Не вдалося відкрити фото."))
        val pixels=IntArray(bitmap.width*bitmap.height);bitmap.getPixels(pixels,0,bitmap.width,0,0,bitmap.width,bitmap.height)
        try{MultiFormatReader().decode(BinaryBitmap(HybridBinarizer(RGBLuminanceSource(bitmap.width,bitmap.height,pixels))),mapOf(DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE),DecodeHintType.TRY_HARDER to true)).text}finally{bitmap.recycle()}
    };resolve(result)}catch(failure:Exception){if(failure is CancellationException)throw failure;vm.notice.value=L("Не вдалося прочитати QR-код")}}}}
    fun scan(){val options=GmsBarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).enableAutoZoom().build();GmsBarcodeScanning.getClient(context,options).startScan().addOnSuccessListener{resolve(it.rawValue)}.addOnFailureListener{vm.reportFailure(it);menu="code"}}
    fun share(){val qr=code ?: return;scope.launch{try {
        val file=withContext(Dispatchers.Default){val image=Bitmap.createBitmap(1080,1920,Bitmap.Config.ARGB_8888);val canvas=NativeCanvas(image);QRArtwork.background(canvas,1080f,1920f,style)
            val paint=Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG);canvas.drawBitmap(qr,null,RectF(120f,490f,960f,1330f),paint)
            paint.color=android.graphics.Color.WHITE;paint.textAlign=Paint.Align.CENTER;paint.textSize=64f;paint.typeface=android.graphics.Typeface.create("sans-serif-medium",android.graphics.Typeface.NORMAL);canvas.drawText("@"+profile.handle,540f,1440f,paint)
            File(File(context.cacheDir,"exports").apply{mkdirs()},"kadr-qr-${newId()}.png").also{target->target.outputStream().use{image.compress(Bitmap.CompressFormat.PNG,100,it)};image.recycle()}}
        val uri=androidx.core.content.FileProvider.getUriForFile(context,context.packageName+".files",file)
        context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("image/png").putExtra(Intent.EXTRA_STREAM,uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),L("Поділитися")))
    }catch(failure:Exception){if(failure is CancellationException)throw failure;vm.reportFailure(failure)}}}
    Box(Modifier.fillMaxSize()) {
        Canvas(Modifier.matchParentSize()){drawIntoCanvas{QRArtwork.background(it.nativeCanvas,size.width,size.height,style)}}
        Column(Modifier.fillMaxSize().padding(horizontal=28.dp).padding(top=96.dp,bottom=140.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.Center){
            code?.let{Image(it.asImageBitmap(),L("QR-код профілю @")+profile.handle,Modifier.fillMaxWidth().aspectRatio(1f).clip(RoundedCornerShape(30.dp)))} ?: CircularProgressIndicator()
            Spacer(Modifier.height(22.dp));Text(profile.name,color=Color.White,style=MaterialTheme.typography.headlineSmall,fontWeight=FontWeight.Bold,textAlign=TextAlign.Center);Text("@"+profile.handle,color=Color.White.copy(alpha=.85f),style=MaterialTheme.typography.titleMedium)
        }
        Box(Modifier.fillMaxWidth().statusBarsPadding()){FloatingHeader(L("Мій QR-код"),back){CircleAction(Icons.Outlined.QrCodeScanner,L("Сканувати QR-код"),::scan,visualSize=44.dp)}}
        Surface(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(16.dp).fillMaxWidth(),shape=MaterialTheme.shapes.extraLarge,color=MaterialTheme.colorScheme.surfaceContainerHigh) {
            Row(Modifier.padding(8.dp),horizontalArrangement=Arrangement.spacedBy(6.dp)){
                listOf(Triple(L("Фон"),Icons.Outlined.Palette,{menu="background"}),Triple(L("Код"),Icons.Outlined.QrCode,{menu="code"}),Triple(L("Поділитися"),Icons.Outlined.Share,{share()})).forEach{(text,icon,action)->TextButton(onClick=action,modifier=Modifier.weight(1f),shapes=ButtonDefaults.shapes()){Column(horizontalAlignment=Alignment.CenterHorizontally){Icon(icon,null);Text(text,style=MaterialTheme.typography.labelMedium,maxLines=1)}}}
            }
        }
    }
    menu?.let{page->ModalBottomSheet(onDismissRequest={menu=null}){
        Column(Modifier.fillMaxWidth().padding(20.dp).navigationBarsPadding(),verticalArrangement=Arrangement.spacedBy(12.dp)){
            Text(when(page){"palettes"->L("Палітра");"patterns"->L("Візерунок");"colors"->L("Твої кольори");"code"->L("Вигляд коду");else->L("Фон QR-коду")},style=MaterialTheme.typography.headlineSmall)
            when(page){
                "background"->listOf(L("Палітра") to "palettes",L("Візерунок") to "patterns",L("Власні кольори") to "colors").forEach{(title,target)->IslandListItem(headlineContent={Text(title)},leadingContent={Icon(Icons.Outlined.Palette,null)},onClick={menu=target})}
                "palettes" -> LazyVerticalGrid(
                    columns = GridCells.Fixed(3), modifier = Modifier.height(320.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    items(QRArtwork.palettes.indices.filter{if(it<12)RemoteGovernance.allowed("qr_palette",it.toString(),runtime)else RemoteGovernance.allowed("seasonal",listOf("winter","spring","summer","autumn")[it-12],runtime)}) { index ->
                        val palette = QRArtwork.palettes[index]
                        val brush = androidx.compose.ui.graphics.Brush.linearGradient(listOf(
                            Color(0xff000000.toInt() or palette.first), Color(0xff000000.toInt() or palette.second)
                        ))
                        Column(
                            modifier = Modifier.clip(MaterialTheme.shapes.large).background(brush)
                                .clickable { update(style.copy(palette=index,gradientStart=null,gradientEnd=null)) }.padding(14.dp),
                            horizontalAlignment = Alignment.CenterHorizontally
                        ) {
                            Icon(if(style.palette==index) Icons.Outlined.Check else Icons.Outlined.Palette, null, tint=Color.White)
                            Text(QRArtwork.names[index],color=Color.White,style=MaterialTheme.typography.labelMedium,maxLines=1)
                        }
                    }
                }
                "patterns"->LazyVerticalGrid(GridCells.Fixed(3),Modifier.height(320.dp),verticalArrangement=Arrangement.spacedBy(8.dp),horizontalArrangement=Arrangement.spacedBy(8.dp)){items((0 until 12).filter{RemoteGovernance.allowed("qr_pattern",it.toString(),runtime)}){index->FilterChip(selected=style.pattern==index,onClick={update(style.copy(pattern=index))},label={Text(QRArtwork.patterns[index],maxLines=1)})}}
                "colors"->{val first=rememberTextFieldState(style.gradientStart.orEmpty());val second=rememberTextFieldState(style.gradientEnd.orEmpty());OutlinedTextField(state=first,label={Text(L("Перший колір"))},prefix={Text("#")},modifier=Modifier.fillMaxWidth());OutlinedTextField(state=second,label={Text(L("Другий колір"))},prefix={Text("#")},modifier=Modifier.fillMaxWidth());Button(onClick={update(style.copy(gradientStart=first.text.toString(),gradientEnd=second.text.toString()))},enabled=Regex("[A-Fa-f0-9]{6}").matches(first.text)&&Regex("[A-Fa-f0-9]{6}").matches(second.text),shapes=ButtonDefaults.shapes()){Text(L("Застосувати"))}}
                "code"->{ListItem(headlineContent={Text(L("Заокруглені маркери"))},trailingContent={Switch(style.roundedEyes,{update(style.copy(roundedEyes=it))})});IslandListItem(headlineContent={Text(L("Сканувати QR-код"))},leadingContent={Icon(Icons.Outlined.QrCodeScanner,null)},onClick={menu=null;scan()});IslandListItem(headlineContent={Text(L("Вибрати фото"))},leadingContent={Icon(Icons.Outlined.Photo,null)},onClick={fromPhoto.launch("image/*")})}
            }
        }
    }}
}
