package main

import (
	"io"
	"log"
	"net"
	"os"
	"time"
)

func forward(c net.Conn, upstream string) {
	defer c.Close()
	u, err := net.DialTimeout("tcp", upstream, 5*time.Second)
	if err != nil {
		return
	}
	defer u.Close()
	deadline := time.Now().Add(time.Hour)
	if c.SetDeadline(deadline) != nil || u.SetDeadline(deadline) != nil {
		return
	}
	done := make(chan struct{}, 2)
	copyStream := func(dst, src net.Conn) {
		_, err := io.Copy(dst, src)
		if err != nil {
			dst.Close()
		} else if tcp, ok := dst.(*net.TCPConn); ok {
			tcp.CloseWrite()
		}
		done <- struct{}{}
	}
	go copyStream(u, c)
	go copyStream(c, u)
	<-done
	<-done
}

func main() {
	upstream := os.Getenv("NOCT_UPSTREAM")
	if _, _, err := net.SplitHostPort(upstream); err != nil {
		log.Print("invalid upstream")
		os.Exit(1)
	}
	listener, err := net.Listen("tcp", ":8443")
	if err != nil {
		log.Print("bridge bind failed")
		os.Exit(1)
	}
	defer listener.Close()
	slots := make(chan struct{}, 128)
	for {
		c, err := listener.Accept()
		if err != nil {
			log.Print("bridge accept failed")
			os.Exit(1)
		}
		select {
		case slots <- struct{}{}:
			go func() { defer func() { <-slots }(); forward(c, upstream) }()
		default:
			c.Close()
		}
	}
}
