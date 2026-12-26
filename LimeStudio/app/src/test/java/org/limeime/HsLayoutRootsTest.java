/*
 * Copyright 2026, The LimeIME Open Source Project
 */
package org.limeime;

import static org.junit.Assert.assertTrue;

import org.junit.Test;
import org.w3c.dom.Element;
import org.w3c.dom.NodeList;

import java.io.File;
import java.util.HashSet;
import java.util.Set;

import javax.xml.parsers.DocumentBuilderFactory;

/** The codes of 華象 use every character key of a standard keyboard but `. */
public class HsLayoutRootsTest {

    @Test
    public void everyRootHasAKey() throws Exception {
        File folder = new File("src/main/res/xml");
        if (!folder.isDirectory()) folder = new File("app/src/main/res/xml");
        NodeList nodes = DocumentBuilderFactory.newInstance().newDocumentBuilder()
                .parse(new File(folder, "lime_hs.xml")).getElementsByTagName("Key");
        Set<String> typed = new HashSet<>();
        for (int i = 0; i < nodes.getLength(); i++) {
            Element key = (Element) nodes.item(i);
            int code = Integer.parseInt(key.getAttribute("limehd:codes"));
            if (code > 32) typed.add(String.valueOf((char) code));
            typed.add(key.getAttribute("limehd:popupCharacters").replace("\\\\", "\\"));
        }
        for (char root : "',-./0123456789;=[\\]abcdefghijklmnopqrstuvwxyz".toCharArray()) {
            assertTrue("lime_hs: " + root, typed.contains(String.valueOf(root)));
        }
    }
}
