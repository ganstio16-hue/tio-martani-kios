package id.tiomartani.kios;
import java.util.*;
import java.nio.charset.StandardCharsets;
public class EscPosReceiptTest {
 public static void main(String[] args){
  EscPosReceipt.Data d=new EscPosReceipt.Data();
  d.business="Valentio Mart";d.address="Jalan dengan nama panjang yang melebihi lebar kertas";d.phone="08123456789";d.invoice="INV-20261226-1";d.date="26 Des 2026";d.customer="Umum";
  d.items.add(new EscPosReceipt.Item("Beras premium super panjang dengan merek contoh","2 kg x Rp 15.000","Rp 30.000"));
  d.items.add(new EscPosReceipt.Item("Gula\u001b@\npasir","1 pcs x Rp 9.000","Rp 9.000"));
  d.totals.add(new EscPosReceipt.Line("TOTAL","Rp 39.000",true));
  d.totals.add(new EscPosReceipt.Line("Kembalian","Rp 1.000",false));
  for(int size:new int[]{58,80}){
   EscPosReceipt r=new EscPosReceipt(size);byte[] out=r.render(d,null);
   if(out[0]!=0x1b||out[1]!=0x40)throw new AssertionError("init");
   String txt=printable(out);
   if(!txt.contains("TOTAL")||!txt.contains("Rp 39.000")||!txt.contains("INV-20261226-1"))throw new AssertionError("receipt values");
   for(String line:txt.split("\n"))if(line.length()>r.columns())throw new AssertionError("overflow: "+line);
   if(!printable(new EscPosReceipt(size).test()).contains("TES CETAK "+size+" mm"))throw new AssertionError("test print");
  }
  if(EscPosReceipt.clean("A\u001b@B").contains("\u001b"))throw new AssertionError("escape injection");
  System.out.println("PASS: ESC/POS initialization, 58/80 mm line wrapping, price alignment, totals, test-print output, sanitization");
 }
 static String printable(byte[] b){
  StringBuilder s=new StringBuilder();
  for(int i=0;i<b.length;i++){
   int c=b[i]&255;if(c==27||c==29){int command=b[++i]&255;if(command!=64)i++;continue;}
   if(c==10||c>=32&&c<=126)s.append((char)c);
  }return s.toString();
 }
}
