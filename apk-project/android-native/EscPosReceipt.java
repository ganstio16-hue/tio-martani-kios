package id.tiomartani.kios;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.text.Normalizer;
import java.util.ArrayList;
import java.util.List;

/** Plain text ESC/POS receipt, with optional pre-rendered logo commands. */
final class EscPosReceipt {
    static final class Line {
        final String label, value;
        final boolean bold;
        Line(String label,String value,boolean bold){this.label=label;this.value=value;this.bold=bold;}
    }
    static final class Item {
        final String name, description, subtotal;
        Item(String name,String description,String subtotal){this.name=name;this.description=description;this.subtotal=subtotal;}
    }
    static final class Data {
        String business="",address="",phone="",invoice="",date="",customer="";
        final List<Item> items=new ArrayList<>();
        final List<Line> totals=new ArrayList<>();
    }
    private final int columns;
    private final ByteArrayOutputStream out=new ByteArrayOutputStream();
    EscPosReceipt(int paper){columns=paper==80?48:32;}
    int columns(){return columns;}
    static String clean(String s){
        if(s==null)return "";
        // Limit printer input to printable text and remove escape/control characters.
        String plain=Normalizer.normalize(s,Normalizer.Form.NFD).replaceAll("\\p{M}+","");
        return plain.replace("Rp\u00a0","Rp ").replace("\u00a0"," ").replace("×","x").replace("−","-").replace("–","-").replace("—","-").replaceAll("[\\p{Cntrl}]"," ").replaceAll("[^ -~]","?").replaceAll(" +"," ").trim();
    }
    static List<String> wrap(String text,int max){
        List<String> lines=new ArrayList<>();
        String rest=clean(text);max=Math.max(1,max);
        while(rest.length()>max){
            int split=rest.lastIndexOf(' ',max);
            if(split<1)split=max;
            lines.add(rest.substring(0,split).trim());rest=rest.substring(split).trim();
        }
        if(!rest.isEmpty())lines.add(rest);
        return lines;
    }
    private void bytes(int... values){for(int v:values)out.write(v);}
    private void raw(byte[] values){if(values!=null)out.write(values,0,values.length);}
    private void text(String value){raw(value.getBytes(StandardCharsets.US_ASCII));bytes(10);}
    private void line(String value){for(String l:wrap(value,columns))text(l);}
    private void align(int value){bytes(0x1b,0x61,value);}
    private void bold(boolean on){bytes(0x1b,0x45,on?1:0);}
    private void rule(){text(repeat('-',columns));}
    private static String repeat(char c,int n){StringBuilder s=new StringBuilder();for(int i=0;i<n;i++)s.append(c);return s.toString();}
    private void pair(String label,String value,boolean strong){
        String l=clean(label),v=clean(value);bold(strong);
        int available=columns-v.length()-1;
        if(v.length()>columns){line(l);line(v);}
        else if(available>=4){
            List<String> ls=wrap(l,available);
            for(int i=0;i<ls.size()-1;i++)text(ls.get(i));
            String last=ls.isEmpty()?"":ls.get(ls.size()-1);
            text(last+repeat(' ',columns-last.length()-v.length())+v);
        }else{line(l);text(repeat(' ',Math.max(0,columns-v.length()))+v);}
        bold(false);
    }
    byte[] render(Data d,byte[] logo){
        bytes(0x1b,0x40); // Initialize printer, normal char width, left/right defaults.
        bytes(0x1b,0x4d,0,0x1d,0x21,0);
        align(1);
        if(logo!=null&&logo.length>0){raw(logo);bytes(10);}
        bold(true);line(d.business.isEmpty()?"Nota Penjualan":d.business);bold(false);
        line(d.address);if(!clean(d.phone).isEmpty())line("Telp: "+d.phone);
        line("NOTA PENJUALAN");align(0);rule();
        line("No: "+d.invoice);line(d.date);line("Pelanggan: "+(clean(d.customer).isEmpty()?"Umum":d.customer));
        rule();
        for(Item item:d.items){bold(true);line(item.name);bold(false);pair(item.description,item.subtotal,false);}
        rule();for(Line row:d.totals)pair(row.label,row.value,row.bold);
        rule();align(1);line("Terima kasih sudah berbelanja");align(0);
        bytes(10,10,10); // feed, do not cut on portable thermal printers
        return out.toByteArray();
    }
    byte[] test(){
        bytes(0x1b,0x40,0x1b,0x4d,0,0x1d,0x21,0);align(1);bold(true);line("ADN CASHIER");bold(false);line("TES CETAK "+(columns==32?"58 mm":"80 mm"));align(0);
        rule();line("Koneksi Bluetooth berhasil.");pair("Contoh barang x 2","Rp 10.000",false);rule();pair("TOTAL","Rp 10.000",true);rule();
        text("|"+repeat(' ',columns-2)+"|");align(1);line("Pastikan garis muat satu baris.");align(0);bytes(10,10,10);return out.toByteArray();
    }
}
