package com.antonkarpenko.ffmpegkit;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import androidx.test.ext.junit.runners.AndroidJUnit4;

import org.junit.Test;
import org.junit.runner.RunWith;

import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * An Error thrown by an app's callback (an OutOfMemoryError, say) escapes FFmpegKitConfig's
 * catch (Exception) and is left pending on the native callback thread. Without the native
 * exception check, the next JNI call on that thread aborts a debuggable process (issue #177).
 *
 * Needs the native libraries in android/libs (built by android.sh) and a device or emulator:
 * ./gradlew :ffmpeg-kit-android-lib:connectedDebugAndroidTest
 */
@RunWith(AndroidJUnit4.class)
public class CallbackErrorTest {

    private static final String LOG_COMMAND = "-hide_banner -version";

    // -re paces the 2 s of input in real time, so statistics are reported during the run.
    private static final String STATISTICS_COMMAND =
            "-hide_banner -re -f lavfi -i testsrc=duration=2:size=64x64:rate=25 -f null -";

    @Test
    public void logCallbacksStillRunAfterOneThrowsAnError() throws InterruptedException {
        final AtomicInteger thrown = new AtomicInteger();
        final FFmpegSession throwing = run(LOG_COMMAND, log -> {
            thrown.incrementAndGet();
            throw new AssertionError("thrown by a log callback");
        }, null);
        assertTrue("the throwing callback ran", thrown.get() > 0);
        assertTrue(ReturnCode.isSuccess(throwing.getReturnCode()));

        assertLaterSessionDeliversLogs();
    }

    @Test
    public void statisticsCallbacksStillRunAfterOneThrowsAnError() throws InterruptedException {
        final AtomicInteger thrown = new AtomicInteger();
        final FFmpegSession throwing = run(STATISTICS_COMMAND, null, statistics -> {
            thrown.incrementAndGet();
            throw new AssertionError("thrown by a statistics callback");
        });
        assertTrue("the throwing callback ran", thrown.get() > 0);
        assertTrue(ReturnCode.isSuccess(throwing.getReturnCode()));

        assertLaterSessionDeliversLogs();
    }

    private static void assertLaterSessionDeliversLogs() throws InterruptedException {
        final StringBuffer delivered = new StringBuffer();
        final FFmpegSession later = run(LOG_COMMAND, log -> delivered.append(log.getMessage()), null);
        final List<Log> logs = later.getAllLogs(5000);
        assertTrue(ReturnCode.isSuccess(later.getReturnCode()));
        assertTrue("logs reached the session", logs.size() > 0);
        assertTrue("logs reached the callback", delivered.toString().contains("ffmpeg version"));
    }

    private static FFmpegSession run(final String command, final LogCallback logCallback,
                                     final StatisticsCallback statisticsCallback) throws InterruptedException {
        final CountDownLatch done = new CountDownLatch(1);
        final FFmpegSession session = FFmpegKit.executeAsync(command, s -> done.countDown(), logCallback, statisticsCallback);
        assertTrue("session finished", done.await(60, TimeUnit.SECONDS));
        session.getAllLogs(5000);
        assertEquals(0, FFmpegKitConfig.messagesInTransmit(session.getSessionId()));
        return session;
    }
}
