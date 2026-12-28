package app.perekid

import android.Manifest
import android.app.Activity
import android.app.DownloadManager
import android.app.Notification
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.WindowManager
import android.webkit.MimeTypeMap
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var picking: MethodChannel.Result? = null
    private var launchData: Map<String, Any?>? = null
    private val readers = HashMap<Int, InputStream>()
    private val writers = HashMap<Int, Pair<Uri, OutputStream>>()
    private var nextHandle = 1
    private var multicast: WifiManager.MulticastLock? = null
    private var busy = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) readIntent(intent)
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "perekid/native")
        channel?.setMethodCallHandler { call, result -> handle(call, result) }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        readIntent(intent)
        if (launchData != null) channel?.invokeMethod("onLaunchData", null)
    }

    override fun onDestroy() {
        multicast?.let { if (it.isHeld) it.release() }
        super.onDestroy()
    }

    /** QR-ссылка perekid:// или «Поделиться» из другого приложения. */
    private fun readIntent(intent: Intent?) {
        if (intent == null) return
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        when (intent.action) {
            Intent.ACTION_VIEW -> {
                val data = intent.data
                if (data?.scheme == "perekid") launchData = mapOf("link" to data.toString())
            }
            Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE -> {
                val uris = ArrayList<Uri>()
                intent.clipData?.let { clip ->
                    for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let { uris.add(it) }
                }
                if (uris.isEmpty()) {
                    @Suppress("DEPRECATION")
                    (intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))?.let { uris.add(it) }
                }
                // Только content://, чтобы чужое приложение не подсунуло наши внутренние файлы.
                val files = uris.filter { it.scheme == "content" }.mapNotNull { describe(it) }
                val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
                // Заполнено, если устройство выбрали прямо в меню «Поделиться».
                val target = intent.getStringExtra(Intent.EXTRA_SHORTCUT_ID)
                if (files.isNotEmpty()) launchData = mapOf("files" to files, "target" to target)
                else if (text != null) launchData = mapOf("text" to text, "target" to target)
            }
        }
    }

    private fun describe(uri: Uri): Map<String, Any>? = try {
        var name = "file"
        var size = -1L
        contentResolver.query(uri, null, null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                val n = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val s = c.getColumnIndex(OpenableColumns.SIZE)
                if (n >= 0 && !c.isNull(n)) name = c.getString(n)
                if (s >= 0 && !c.isNull(s)) size = c.getLong(s)
            }
        }
        if (size < 0) {
            size = contentResolver.openFileDescriptor(uri, "r")?.use { it.statSize } ?: -1L
        }
        if (size < 0) null else mapOf("uri" to uri.toString(), "name" to name, "size" to size)
    } catch (e: Exception) {
        null
    }

    /** Файловые операции идут по очереди вне главного потока. */
    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        io.execute {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (e: Exception) {
                main.post { result.error("io", e.message, null) }
            }
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "deviceInfo" -> {
                val name = Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)
                    ?: Build.MODEL
                result.success(mapOf("name" to name, "dataDir" to filesDir.absolutePath))
            }
            "pickFiles" -> pickFiles(result)
            "takeLaunchData" -> {
                result.success(launchData)
                launchData = null
            }
            "openRead" -> background(result) {
                val stream = contentResolver.openInputStream(Uri.parse(call.argument<String>("uri")))
                    ?: throw IllegalStateException("Файл недоступен")
                val handle = nextHandle++
                readers[handle] = stream
                handle
            }
            "read" -> background(result) {
                val stream = readers[call.argument<Int>("handle")!!]!!
                val buffer = ByteArray(call.argument<Int>("length")!!)
                val count = stream.read(buffer)
                if (count <= 0) ByteArray(0) else buffer.copyOf(count)
            }
            "closeRead" -> background(result) {
                readers.remove(call.argument<Int>("handle")!!)?.close()
                null
            }
            "createFile" -> background(result) { createFile(call.argument<String>("name")!!) }
            "writeFile" -> background(result) {
                writers[call.argument<Int>("handle")!!]!!.second.write(call.argument<ByteArray>("bytes")!!)
                null
            }
            "finishFile" -> background(result) { finishFile(call.argument<Int>("handle")!!) }
            "abortFile" -> background(result) {
                writers.remove(call.argument<Int>("handle")!!)?.let { (uri, stream) ->
                    stream.close()
                    contentResolver.delete(uri, null, null)
                }
                null
            }
            "open" -> result.success(open(call.argument<String>("location")!!))
            "openDownloads" -> {
                try {
                    startActivity(Intent(DownloadManager.ACTION_VIEW_DOWNLOADS))
                } catch (e: Exception) {
                    // На устройстве нет приложения «Загрузки».
                }
                result.success(null)
            }
            "scanQr" -> scanQr(result)
            "prepareNetwork" -> result.success(prepareNetwork())
            "notify" -> {
                Notifications.manager(this).notify(
                    (System.currentTimeMillis() % 100000).toInt() + 10,
                    Notifications.build(this, Notifications.EVENTS,
                        call.argument<String>("title")!!, call.argument<String>("body")!!))
                result.success(null)
            }
            "setBusy" -> {
                setBusy(call.argument<Boolean>("busy") == true, call.argument<String>("text"))
                result.success(null)
            }
            "progress" -> {
                showProgress(call.argument<String>("text")!!, call.argument<Int>("percent")!!)
                result.success(null)
            }
            "notificationsEnabled" -> result.success(Notifications.manager(this).areNotificationsEnabled())
            "openNotificationSettings" -> {
                startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
                result.success(null)
            }
            "setShareTargets" -> {
                setShareTargets(call.argument<List<Map<String, String>>>("targets")!!)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun pickFiles(result: MethodChannel.Result) {
        if (picking != null) {
            result.success(emptyList<Any>())
            return
        }
        picking = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        startActivityForResult(intent, 1)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != 1) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = picking ?: return
        picking = null
        val uris = ArrayList<Uri>()
        if (resultCode == Activity.RESULT_OK && data != null) {
            val clip = data.clipData
            if (clip != null) {
                for (i in 0 until clip.itemCount) uris.add(clip.getItemAt(i).uri)
            } else {
                data.data?.let { uris.add(it) }
            }
        }
        background(result) { uris.mapNotNull { describe(it) } }
    }

    private fun createFile(name: String): Int {
        val mime = MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase())
            ?: "application/octet-stream"
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, name)
            put(MediaStore.Downloads.MIME_TYPE, mime)
            put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/Pereкид")
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("Не удалось создать файл")
        val stream = contentResolver.openOutputStream(uri)
            ?: throw IllegalStateException("Не удалось записать файл")
        val handle = nextHandle++
        writers[handle] = Pair(uri, stream)
        return handle
    }

    private fun finishFile(handle: Int): Map<String, Any> {
        val (uri, stream) = writers.remove(handle)!!
        stream.close()
        contentResolver.update(uri,
            ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
        val name = describe(uri)?.get("name") ?: ""
        return mapOf("uri" to uri.toString(), "name" to name)
    }

    private fun open(location: String): Boolean = try {
        val uri = Uri.parse(location)
        if (uri.scheme == "http" || uri.scheme == "https") {
            // Веб-ссылка (страница релиза, .apk для скачивания): открываем как
            // обычную ссылку, без явного MIME-типа — иначе браузер может не
            // подойти под фильтр intent'а.
            startActivity(Intent(Intent.ACTION_VIEW, uri)
                .addCategory(Intent.CATEGORY_BROWSABLE))
        } else {
            startActivity(Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, contentResolver.getType(uri) ?: "*/*")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
        }
        true
    } catch (e: Exception) {
        false
    }

    private fun scanQr(result: MethodChannel.Result) {
        val options = GmsBarcodeScannerOptions.Builder()
            .setBarcodeFormats(Barcode.FORMAT_QR_CODE)
            .enableAutoZoom()
            .build()
        GmsBarcodeScanning.getClient(this, options).startScan()
            .addOnSuccessListener { code -> result.success(code.rawValue) }
            .addOnCanceledListener { result.success(null) }
            .addOnFailureListener { e -> result.error("scan", e.message, null) }
    }

    /** Разрешает multicast; при VPN направляет сокеты в Wi-Fi. Возвращает, включён ли VPN. */
    private fun prepareNetwork(): Boolean {
        if (multicast == null) {
            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            multicast = wifi.createMulticastLock("perekid").apply {
                setReferenceCounted(false)
                acquire()
            }
        }
        val connectivity = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        var vpn = false
        var local: android.net.Network? = null
        @Suppress("DEPRECATION")
        for (network in connectivity.allNetworks) {
            val caps = connectivity.getNetworkCapabilities(network) ?: continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) vpn = true
            else if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) local = network
        }
        connectivity.bindProcessToNetwork(if (vpn) local else null)
        return vpn
    }

    private fun showProgress(text: String, percent: Int) {
        if (!busy) return
        val notification = Notification.Builder(this, Notifications.PROGRESS)
            .setSmallIcon(R.drawable.ic_stat)
            .setContentTitle("$percent%")
            .setContentText(text)
            .setProgress(100, percent, false)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .build()
        Notifications.manager(this).notify(1, notification)
    }

    private fun setShareTargets(targets: List<Map<String, String>>) {
        try {
            val manager = getSystemService(ShortcutManager::class.java)
            manager.dynamicShortcuts = targets.take(4).map { target ->
                ShortcutInfo.Builder(this, target["id"]!!)
                    .setShortLabel(target["name"]!!)
                    .setLongLived(true)
                    .setCategories(setOf("app.perekid.category.SHARE_TARGET"))
                    .setIcon(Icon.createWithResource(this, R.mipmap.ic_launcher))
                    .setIntent(Intent(this, MainActivity::class.java).setAction(Intent.ACTION_VIEW))
                    .build()
            }
        } catch (e: Exception) {
            // Оболочка не поддерживает ярлыки — останется обычное «Поделиться».
        }
    }

    private fun setBusy(busy: Boolean, text: String?) {
        this.busy = busy
        val service = Intent(this, TransferService::class.java).putExtra("text", text)
        try {
            if (busy) {
                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                startForegroundService(service)
            } else {
                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                // Сервис сам вызывает startForeground и останавливается: так Android не падает
                // на очень быстрых передачах.
                startService(service.setAction("stop"))
            }
        } catch (e: Exception) {
            // Из фона Android может запретить запуск сервиса — передача продолжится без него.
        }
    }
}
