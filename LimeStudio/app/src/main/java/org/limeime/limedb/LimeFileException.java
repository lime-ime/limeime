package org.limeime.limedb;

/** LIME refused a file, and the data of the user is unchanged. */
public class LimeFileException extends RuntimeException {

    /** The text for the user */
    public final int messageId;

    public LimeFileException(int messageId, String detail) {
        this(messageId, detail, null);
    }

    public LimeFileException(int messageId, String detail, Throwable cause) {
        super(detail, cause);
        this.messageId = messageId;
    }
}
