// From the repository root: java tool/GenerateTvArtwork.java
// Use the existing BiliSail mark and the bundled Douyin Sans (SIL OFL 1.1).
import java.awt.*;
import java.awt.geom.Path2D;
import java.awt.image.BufferedImage;
import java.io.File;
import java.nio.file.Files;
import java.nio.file.Path;
import javax.imageio.ImageIO;

class GenerateTvArtwork {
    public static void main(String[] args) throws Exception {
        var logo = ImageIO.read(new File("assets/branding/app_icon.png"));
        var font = Font.createFont(Font.TRUETYPE_FONT, new File("assets/fonts/douyin_sans/DouyinSansBold.ttf"));
        var root = Path.of(args.length > 0 ? args[0] : "android/app/src");
        for (var test : new boolean[] {false, true}) {
            var res = root.resolve(test ? "tvDevelopment/res" : "tvProduction/res");
            for (var banner : new boolean[] {true, false}) {
                int width = banner ? 320 : 160;
                int height = banner ? 180 : 160;
                var image = new BufferedImage(width, height, BufferedImage.TYPE_INT_RGB);
                var g = image.createGraphics();
                g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
                g.setRenderingHint(RenderingHints.KEY_TEXT_ANTIALIASING, RenderingHints.VALUE_TEXT_ANTIALIAS_ON);
                g.setPaint(new GradientPaint(0, 0, new Color(0x102441), width, height, new Color(0x155577)));
                g.fillRect(0, 0, width, height);
                var wave = new Path2D.Double();
                wave.moveTo(0, height * .89);
                wave.curveTo(width * .29, height, width * .7, height * .69, width, height * .8);
                wave.lineTo(width, height);
                wave.lineTo(0, height);
                wave.closePath();
                g.setColor(new Color(0x158AB0));
                g.fill(wave);
                int size = banner ? 106 : test ? 116 : 136;
                g.drawImage(logo.getScaledInstance(size, size, Image.SCALE_AREA_AVERAGING),
                        banner ? 24 : (width - size) / 2, !banner && test ? 6 : (height - size) / 2, null);
                if (banner) {
                    g.setColor(Color.WHITE);
                    g.setFont(font.deriveFont(43f));
                    g.drawString("BiliSail", 146, 89);
                    g.setFont(font.deriveFont(23f));
                    g.drawString("\u54d4\u5e06", 148, 123);
                }
                if (test) {
                    int x = banner ? 211 : 38;
                    int y = banner ? 99 : 117;
                    g.setColor(new Color(0xFFE096));
                    g.fillRoundRect(x, y, 84, 30, 12, 12);
                    g.setColor(new Color(0x132641));
                    g.setFont(font.deriveFont(21f));
                    g.drawString("\u6d4b\u8bd5\u7248", x + 10, y + 23);
                }
                g.dispose();
                var file = res.resolve(banner ? "drawable-xhdpi/tv_banner.png" : "mipmap-xhdpi/ic_tv_launcher.png");
                Files.createDirectories(file.getParent());
                ImageIO.write(image, "png", file.toFile());
            }
        }
    }
}
